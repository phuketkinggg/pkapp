-- Online check in for room guests (feature guest_checkin) and weekly auto pay (feature card_weekly).
-- The guest opens checkin.html?t=<stays.ci_token> from their booking emails: scans their passport (read by the AI),
-- checks their details, and saves a card through Stripe (a setup page, nothing is charged).
-- The saved card stands in for the room deposit and the bike deposit, and can pay the guest's bill every week.
-- Passport details live in their own table, never in the customer list, so they do not load onto every staff phone.

alter table public.stays add column if not exists ci_token uuid not null default gen_random_uuid();
create unique index if not exists stays_ci_token_key on public.stays (ci_token);

create table if not exists public.guest_ids (
  customer_id uuid primary key references public.customers(id) on delete cascade,
  passport_no text, nationality text, birth_date date, home_address text, full_name text,
  photo_path text, photo_at timestamptz, updated_at timestamptz not null default now()
);
alter table public.guest_ids enable row level security;
revoke all on public.guest_ids from anon, authenticated;

create table if not exists public.saved_cards (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete cascade,
  account text not null default 'main', stripe_customer text not null, payment_method text not null,
  brand text, last4 text, exp_month int, exp_year int,
  auto_weekly boolean not null default false, consent text, created_at timestamptz not null default now(), removed_at timestamptz
);
create index if not exists saved_cards_customer on public.saved_cards (customer_id) where removed_at is null;
alter table public.saved_cards enable row level security;
revoke all on public.saved_cards from anon, authenticated;

create table if not exists public.card_charges (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete cascade, card_id uuid references public.saved_cards(id) on delete set null,
  kind text not null, amount_thb int not null, fee_thb int not null default 0, note text, rental_id uuid, stay_id uuid,
  pi text, ok boolean not null, error text, by_staff uuid, at timestamptz not null default now()
);
create index if not exists card_charges_customer on public.card_charges (customer_id, at desc);
alter table public.card_charges enable row level security;
revoke all on public.card_charges from anon, authenticated;

-- the passport photos: a private bucket, only managers can open them (signed links), the server uploads and deletes
insert into storage.buckets (id, name, public) values ('guest-docs', 'guest-docs', false) on conflict (id) do nothing;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'guest docs managers read') then
    create policy "guest docs managers read" on storage.objects for select to authenticated using (bucket_id = 'guest-docs' and private.staff_role() = 'manager');
  end if;
end $$;

-- settings for the page: deposits, the authorisation text, the business name
create or replace function private.ci_cfg() returns jsonb language sql stable security definer set search_path = '' as $f$
  select jsonb_build_object(
    'room_deposit', coalesce((w->>'ci_deposit')::int, 1000),
    'bike_deposit', coalesce((w->>'ci_bike_deposit')::int, 3000),
    'weekly', private.feature('card_weekly', true),
    'weekday', coalesce(w->>'ci_weekday', 'Friday'),
    'biz', coalesce(private.biz_stay(), private.biz_main()))
  from (select coalesce((select value::jsonb from public.app_settings where key = 'welcome_email'), '{}'::jsonb) w) x
$f$;

create or replace function private.ci_consent(p_biz text, p_weekly boolean) returns text language sql immutable set search_path = '' as $f$
  select 'I authorise ' || coalesce(p_biz, 'the business') || ' to save this card and charge it for my stay bills'
    || case when p_weekly then ', including weekly if I ask for weekly payments,' else '' end
    || ' and for any damage, missing items, lost keys or unpaid bills, including on rented vehicles, up to their cost.'
$f$;

-- the agreement the guest accepts when they save a card (shown on the Stripe page and printed on the check in form)
create or replace function public.checkin_consent() returns text language sql stable security definer set search_path = '' as $f$
  select private.ci_consent(c->>'biz', (c->>'weekly')::boolean) from private.ci_cfg() c
$f$;

-- what a guest sees on their check in page (the server only)
create or replace function public.checkin_get(p_token uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare st public.stays; c public.customers; g public.guest_ids; k public.saved_cards; cfg jsonb := private.ci_cfg();
begin
  select * into st from public.stays where ci_token = p_token and status in ('booked', 'in');
  if st.id is null or st.check_out < private.bkk_today() then return null; end if;
  select * into c from public.customers where id = st.customer_id;
  select * into g from public.guest_ids where customer_id = c.id;
  select * into k from public.saved_cards where customer_id = c.id and removed_at is null order by created_at desc limit 1;
  return jsonb_build_object('stay_id', st.id, 'customer_id', c.id, 'name', c.name, 'email', c.email, 'room', (select name from public.rooms where id = st.room_id),
    'check_in', st.check_in, 'check_out', st.check_out, 'nights', st.check_out - st.check_in, 'cfg', cfg,
    'consent', private.ci_consent(cfg->>'biz', (cfg->>'weekly')::boolean),
    'guest', case when g.customer_id is null then null else jsonb_build_object('full_name', g.full_name, 'nationality', g.nationality, 'birth_date', g.birth_date, 'home_address', g.home_address,
      'passport_end', right(g.passport_no, 3), 'has_passport', g.passport_no is not null, 'has_photo', g.photo_path is not null) end,
    'card', case when k.id is null then null else jsonb_build_object('brand', k.brand, 'last4', k.last4, 'auto_weekly', k.auto_weekly) end);
end $f$;

create or replace function public.checkin_save(p_token uuid, p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare st public.stays; bd date;
begin
  select * into st from public.stays where ci_token = p_token and status in ('booked', 'in');
  if st.id is null then raise exception 'This link has expired.'; end if;
  begin bd := nullif(p->>'birth_date', '')::date; exception when others then bd := null; end;
  insert into public.guest_ids (customer_id) values (st.customer_id) on conflict do nothing;
  update public.guest_ids set
    full_name = coalesce(nullif(left(btrim(p->>'full_name'), 120), ''), full_name),
    passport_no = coalesce(nullif(upper(regexp_replace(left(p->>'passport_no', 30), '\s', '', 'g')), ''), passport_no),
    nationality = coalesce(nullif(left(btrim(p->>'nationality'), 60), ''), nationality),
    birth_date = coalesce(bd, birth_date),
    home_address = coalesce(nullif(left(btrim(p->>'home_address'), 300), ''), home_address),
    updated_at = now()
  where customer_id = st.customer_id;
  if p ? 'auto_weekly' then update public.saved_cards set auto_weekly = (p->>'auto_weekly')::boolean where customer_id = st.customer_id and removed_at is null; end if;
  return public.checkin_get(p_token);
end $f$;

-- a new passport photo: returns the old one so the server deletes it
create or replace function public.checkin_photo_set(p_token uuid, p_path text) returns text language plpgsql security definer set search_path = '' as $f$
declare st public.stays; old text;
begin
  select * into st from public.stays where ci_token = p_token and status in ('booked', 'in');
  if st.id is null then raise exception 'This link has expired.'; end if;
  insert into public.guest_ids (customer_id) values (st.customer_id) on conflict do nothing;
  select photo_path into old from public.guest_ids where customer_id = st.customer_id;
  update public.guest_ids set photo_path = p_path, photo_at = now(), updated_at = now() where customer_id = st.customer_id;
  return old;
end $f$;

-- Stripe saved the card (the server, from the webhook)
create or replace function public.card_saved(p_customer uuid, p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare v uuid; c public.customers; was boolean;
begin
  select * into c from public.customers where id = p_customer;
  if c.id is null then return jsonb_build_object('error', 'no customer'); end if;
  if exists (select 1 from public.saved_cards where payment_method = p->>'payment_method' and removed_at is null) then return jsonb_build_object('already', true); end if;
  select coalesce(bool_or(auto_weekly), false) into was from public.saved_cards where customer_id = p_customer and removed_at is null;
  update public.saved_cards set removed_at = now() where customer_id = p_customer and removed_at is null;
  insert into public.saved_cards (customer_id, account, stripe_customer, payment_method, brand, last4, exp_month, exp_year, consent, auto_weekly)
    values (p_customer, coalesce(p->>'account', 'main'), p->>'stripe_customer', p->>'payment_method', p->>'brand', p->>'last4', (p->>'exp_month')::int, (p->>'exp_year')::int, p->>'consent',
      was or coalesce((p->>'auto_weekly')::boolean, false))
    returning id into v;
  insert into public.notices (kind, customer_id, ref_id, title, detail)
    values ('stay', p_customer, v, 'Card saved: ' || c.name, initcap(coalesce(p->>'brand', 'card')) || ' ending ' || coalesce(p->>'last4', '') || '. It covers the deposits, and can pay their bill.');
  return jsonb_build_object('ok', true, 'id', v);
end $f$;

-- staff: the guest's details and card, for the stay dialog, the printed form and the bike hand over
create or replace function public.card_info(p_customer uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare g public.guest_ids; k public.saved_cards; mgr boolean := private.staff_role() = 'manager';
begin
  if not private.is_desk() then raise exception 'Not allowed.'; end if;
  select * into g from public.guest_ids where customer_id = p_customer;
  select * into k from public.saved_cards where customer_id = p_customer and removed_at is null order by created_at desc limit 1;
  return jsonb_build_object('cfg', private.ci_cfg(), 'consent', public.checkin_consent(),
    'guest', case when g.customer_id is null then null else jsonb_build_object('full_name', g.full_name, 'passport_no', g.passport_no, 'nationality', g.nationality,
      'birth_date', g.birth_date, 'home_address', g.home_address, 'has_photo', g.photo_path is not null, 'photo_path', case when mgr then g.photo_path end, 'updated_at', g.updated_at) end,
    'card', case when k.id is null then null else jsonb_build_object('id', k.id, 'brand', k.brand, 'last4', k.last4, 'exp', lpad(k.exp_month::text, 2, '0') || '/' || right(k.exp_year::text, 2),
      'auto_weekly', k.auto_weekly, 'saved_at', k.created_at) end,
    'charges', coalesce((select jsonb_agg(jsonb_build_object('at', x.at, 'kind', x.kind, 'amount', x.amount_thb, 'fee', x.fee_thb, 'ok', x.ok, 'note', x.note, 'error', x.error) order by x.at desc)
      from (select * from public.card_charges where customer_id = p_customer order by at desc limit 8) x), '[]'::jsonb));
end $f$;

create or replace function public.stay_ci_token(p_stay uuid) returns uuid language plpgsql stable security definer set search_path = '' as $f$
begin
  if not private.is_desk() then raise exception 'Not allowed.'; end if;
  return (select ci_token from public.stays where id = p_stay);
end $f$;

-- which of these stays have the passport details and a saved card (chips on the room cards)
create or replace function public.checkin_status(p_stays uuid[]) returns jsonb language plpgsql stable security definer set search_path = '' as $f$
begin
  if not private.is_desk() then raise exception 'Not allowed.'; end if;
  return coalesce((select jsonb_object_agg(s.id, jsonb_build_object('id', g.passport_no is not null, 'card', k.last4, 'weekly', coalesce(k.auto_weekly, false)))
    from public.stays s left join public.guest_ids g on g.customer_id = s.customer_id
    left join lateral (select last4, auto_weekly from public.saved_cards where customer_id = s.customer_id and removed_at is null order by created_at desc limit 1) k on true
    where s.id = any(p_stays)), '{}'::jsonb);
end $f$;

create or replace function public.card_auto_set(p_customer uuid, p_on boolean) returns jsonb language plpgsql security definer set search_path = '' as $f$
begin
  if not private.is_desk() then raise exception 'Not allowed.'; end if;
  update public.saved_cards set auto_weekly = p_on where customer_id = p_customer and removed_at is null;
  if not found then raise exception 'No saved card.'; end if;
  return jsonb_build_object('ok', true);
end $f$;

-- the server: the card to charge, and whether this staff member may (desk staff and managers)
create or replace function public.card_for(p_customer uuid) returns jsonb language sql stable security definer set search_path = '' as $f$
  select to_jsonb(k) from public.saved_cards k where customer_id = p_customer and removed_at is null order by created_at desc limit 1
$f$;

-- the server: a card charge happened (or failed). Records the money where it belongs.
create or replace function public.card_charge_done(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare cid uuid := (p->>'customer_id')::uuid; amt int := (p->>'amount')::int; fee int := coalesce((p->>'fee')::int, 0); ok boolean := (p->>'ok')::boolean;
  kind text := p->>'kind'; pi text := p->>'pi'; v uuid; r public.rentals; it public.rental_items; nm text;
begin
  -- the same Stripe payment again (a retry): already recorded
  if p->>'pi' is not null and exists (select 1 from public.card_charges q where q.pi = p->>'pi' and q.ok) then return jsonb_build_object('ok', true, 'already', true); end if;
  insert into public.card_charges (customer_id, card_id, kind, amount_thb, fee_thb, note, rental_id, stay_id, pi, ok, error, by_staff)
    values (cid, nullif(p->>'card_id', '')::uuid, kind, amt, fee, left(p->>'note', 300), nullif(p->>'rental_id', '')::uuid, nullif(p->>'stay_id', '')::uuid, pi, ok, left(p->>'error', 300), nullif(p->>'by_staff', '')::uuid);
  select name into nm from public.customers where id = cid;
  if not ok then
    insert into public.notices (kind, customer_id, ref_id, title, detail)
      values ('stay', cid, null, 'Card payment failed: ' || coalesce(nm, 'guest'), to_char(amt, 'FM999,999,990') || ' THB' || case when kind = 'weekly' then ' (weekly bill)' else '' end || '. ' || coalesce(left(p->>'error', 200), '') || ' Collect it at the front desk.');
    return jsonb_build_object('ok', false);
  end if;
  if kind = 'rental' then
    select * into r from public.rentals where id = (p->>'rental_id')::uuid;
    select * into it from public.rental_items where id = r.item_id;
    v := private.pay_insert(cid, null, null, null, amt, 'stripe', private.bkk_today(), coalesce(nullif(p->>'note', ''), 'Rental damage') || ': ' || coalesce(it.name, 'rental') || coalesce(' ' || it.plate, ''));
    update public.payments set rental_id = r.id, stripe_session = pi where id = v;
  else
    perform public.stripe_record(pi, 'bill', cid, amt, 'stripe');
  end if;
  if fee > 0 then perform public.stripe_fee_record(pi, 'bill', cid, fee); end if;
  return jsonb_build_object('ok', true);
end $f$;

-- the server, every week: guests with weekly payments on and something on their bill
create or replace function public.card_weekly_due() returns jsonb language sql stable security definer set search_path = '' as $f$
  select coalesce(jsonb_agg(jsonb_build_object('customer_id', x.customer_id, 'card', to_jsonb(x), 'name', c.name, 'email', c.email,
      'amount', private.customer_owes(x.customer_id) + coalesce((select sum(total_thb) from public.shop_orders where customer_id = x.customer_id and status = 'waiting'), 0)::int)), '[]'::jsonb)
  from public.saved_cards x join public.customers c on c.id = x.customer_id
  where x.removed_at is null and x.auto_weekly and private.feature('card_weekly', true)
    and not exists (select 1 from public.card_charges q where q.customer_id = x.customer_id and q.kind = 'weekly' and q.ok and q.at > now() - interval '5 days')
    and exists (select 1 from public.stays s where (s.customer_id = x.customer_id or x.customer_id = any(coalesce(s.guest_ids, '{}'))) and s.status in ('in', 'booked', 'out')
      and s.check_in <= private.bkk_today() and s.check_out >= private.bkk_today() - 7)
$f$;

-- the server, every day: passport photos to delete (30 days after their last stay ended), and cleared after
create or replace function public.guest_docs_old() returns jsonb language sql stable security definer set search_path = '' as $f$
  select coalesce(jsonb_agg(jsonb_build_object('customer_id', g.customer_id, 'path', g.photo_path)), '[]'::jsonb) from public.guest_ids g
  where g.photo_path is not null and g.photo_at < now() - interval '30 days'
    and not exists (select 1 from public.stays s where s.customer_id = g.customer_id and s.status in ('booked', 'in', 'out') and s.check_out > private.bkk_today() - 30)
$f$;
create or replace function public.guest_docs_cleared(p_customer uuid, p_path text) returns void language sql security definer set search_path = '' as $f$
  update public.guest_ids set photo_path = null where customer_id = p_customer and photo_path = p_path
$f$;

create or replace function public.card_removed(p_customer uuid) returns jsonb language sql security definer set search_path = '' as $f$
  update public.saved_cards set removed_at = now(), auto_weekly = false where customer_id = p_customer and removed_at is null returning jsonb_build_object('payment_method', payment_method, 'account', account)
$f$;

do $$ declare f text; begin
  foreach f in array array['checkin_consent()', 'checkin_get(uuid)', 'checkin_save(uuid,jsonb)', 'checkin_photo_set(uuid,text)', 'card_saved(uuid,jsonb)', 'card_for(uuid)', 'card_charge_done(jsonb)',
    'card_weekly_due()', 'guest_docs_old()', 'guest_docs_cleared(uuid,text)', 'card_removed(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
  foreach f in array array['card_info(uuid)', 'stay_ci_token(uuid)', 'checkin_status(uuid[])', 'card_auto_set(uuid,boolean)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

-- a bike deposit held on the saved card: nothing was taken, so keeping it does not add money here
-- (the card is charged for what is kept, and that charge is recorded as a payment)
do $$ declare d text; begin
  select pg_get_functiondef('public.rental_back(uuid,jsonb)'::regprocedure) into d;
  if position('card_file' in d) = 0 then
    d := replace(d, 'if kept = ''kept'' and r.deposit_thb > 0 then', 'if kept = ''kept'' and r.deposit_thb > 0 and coalesce(r.deposit_method, '''') <> ''card_file'' then');
    if position('card_file' in d) = 0 then raise notice 'rental_back is an older version here, skipped'; else execute d; end if;
  end if;
exception when undefined_function then raise notice 'no rentals here, skipped';
end $$;

notify pgrst, 'reload schema';
