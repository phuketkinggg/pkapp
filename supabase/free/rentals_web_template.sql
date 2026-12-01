delete from mf.template where name like 'rentals_web:%';
insert into mf.template (ord, phase, kind, name, sql) values (904801, 9, 'patch', 'rentals_web:904801', $TPL$do $p$
begin
  if to_regclass('__P__.rentals') is null then raise notice 'no rentals here, skipped'; return; end if;
  alter table __P__.rentals add column if not exists email text;
  alter table __P__.rentals add column if not exists hold_until timestamptz;
  alter table __P__.rentals add column if not exists web boolean not null default false;
  alter table __P__.rentals add column if not exists stripe_session text;

  -- an unpaid online hold that ran out no longer blocks the vehicle
  execute $f$
create or replace function __Q__.rental_no_overlap() returns trigger language plpgsql security definer set search_path = '' as $q$
declare who text;
begin
  if new.status = 'cancelled' then return new; end if;
  select coalesce(c.name, r.guest_name, 'someone') into who from __P__.rentals r left join __P__.customers c on c.id = r.customer_id
    where r.item_id = new.item_id and r.id <> new.id and r.status not in ('cancelled','back') and (r.hold_until is null or r.hold_until > now())
      and r.starts_on <= new.ends_on and r.ends_on >= new.starts_on limit 1;
  if found then raise exception 'That one is already rented to % for some of those days. Choose another or other dates.', who; end if;
  return new;
end $q$;
$f$;

  -- the website: every vehicle in use with its prices, and whether it is free for the dates asked, with the price for them
  execute $f$
create or replace function __P__.rental_web_list(p_from date, p_to date) returns jsonb language plpgsql stable security definer set search_path = '' as $q$
begin
  if not __Q__.feature('rentals', false) or not __Q__.feature('rentals_web', true) then return jsonb_build_object('on', false); end if;
  return jsonb_build_object('on', true, 'items', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'name', i.name, 'kind', i.kind, 'photo', i.photo_url, 'notes', i.notes,
      'day', i.price_day, 'week', i.price_week, 'month', i.price_month, 'deposit', i.deposit_thb,
      'free', p_from is not null and p_to is not null and p_to >= p_from and p_from >= __Q__.bkk_today() and not exists (select 1 from __P__.rentals r where r.item_id = i.id
        and r.status not in ('cancelled','back') and (r.hold_until is null or r.hold_until > now()) and r.starts_on <= p_to and r.ends_on >= p_from),
      'price', case when p_from is not null and p_to >= p_from then __P__.rental_price(i.id, p_from, p_to) end) order by i.sort, i.name)
    from __P__.rental_items i where i.active), '[]'::jsonb));
end $q$;
$f$;

  -- an order from the website (called by the buy function with full rights): held for 30 minutes while they pay
  execute $f$
create or replace function __P__.rental_web_order(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $q$
declare it __P__.rental_items; f date; t date; nm text := btrim(coalesce(p->>'name','')); em text := lower(btrim(coalesce(p->>'email',''))); rid uuid; price int;
begin
  if not __Q__.feature('rentals', false) or not __Q__.feature('rentals_web', true) then raise exception 'Rentals cannot be booked online right now. WhatsApp us.'; end if;
  begin select * into it from __P__.rental_items where id = (p->>'item_id')::uuid and active; exception when others then it := null; end;
  if it.id is null then raise exception 'Choose a vehicle.'; end if;
  begin f := (p->>'from')::date; t := (p->>'to')::date; exception when others then raise exception 'Choose the dates.'; end;
  if f is null or t is null or t < f then raise exception 'Choose the dates.'; end if;
  if f < __Q__.bkk_today() or f > __Q__.bkk_today() + 365 then raise exception 'Choose dates within the next year.'; end if;
  if char_length(nm) < 2 then raise exception 'Type your full name.'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Type your email.'; end if;
  if (select count(*) from __P__.rentals where web and created_at > now() - interval '1 hour') > 50 then raise exception 'Too many bookings right now. WhatsApp us.'; end if;
  price := __P__.rental_price(it.id, f, t);
  if price < 20 then raise exception 'That vehicle cannot be booked online.'; end if;
  begin
    insert into __P__.rentals (item_id, guest_name, email, phone, starts_on, ends_on, price_thb, deposit_thb, notes, web, hold_until)
      values (it.id, nm, em, nullif(left(btrim(coalesce(p->>'phone','')), 30), ''), f, t, price, it.deposit_thb, nullif(left(btrim(coalesce(p->>'note','')), 300), ''), true, now() + interval '30 minutes')
      returning id into rid;
  exception when raise_exception then raise exception 'Sorry, that one was just booked for some of those days. Choose another or other dates.'; end;
  return jsonb_build_object('id', rid, 'amount', price, 'what', it.name || ', ' || to_char(f, 'FMDD Mon') || ' to ' || to_char(t, 'FMDD Mon YYYY'), 'email', em, 'deposit', it.deposit_thb);
end $q$;
$f$;

  -- paid (from stripe_record): the customer found or added, the rent in the money, the hold gone, a notice for the desk
  execute $f$
create or replace function __Q__.rental_web_paid(p_id uuid, p_session text, p_amount int, p_method text) returns void language plpgsql security definer set search_path = '' as $q$
declare r __P__.rentals; it __P__.rental_items; cid uuid; v uuid;
begin
  select * into r from __P__.rentals where id = p_id for update;
  if r.id is null then return; end if;
  select * into it from __P__.rental_items where id = r.item_id;
  if r.customer_id is null then
    select id into cid from __P__.customers where r.email is not null and lower(email) = r.email order by created_at desc limit 1;
    if cid is null then insert into __P__.customers (name, email, phone, lead_source) values (r.guest_name, r.email, r.phone, 'Website') returning id into cid; end if;
  else cid := r.customer_id; end if;
  update __P__.rentals set customer_id = cid, guest_name = null, hold_until = null, stripe_session = p_session, status = case when status = 'cancelled' then 'booked' else status end where id = r.id;
  v := __Q__.pay_insert(cid, null, null, null, p_amount, coalesce(p_method, 'stripe'), null, 'Rental paid online: ' || it.name);
  update __P__.payments set stripe_session = p_session, rental_id = r.id where id = v;
  insert into __P__.notices (kind, customer_id, ref_id, title, detail)
    values ('package', cid, r.id, 'Website rental: ' || coalesce(r.guest_name, 'a customer') || ', ' || it.name,
      to_char(r.starts_on, 'FMDD Mon') || ' to ' || to_char(r.ends_on, 'FMDD Mon') || ', ' || to_char(p_amount, 'FM999,999,990') || ' THB paid online. Deposit ' || to_char(r.deposit_thb, 'FM999,999,990') || ' THB at hand over.' || coalesce(' Phone: ' || r.phone || '.', ''));
end $q$;
$f$;

  -- after paying, the website asks if it went through
  execute $f$
create or replace function __P__.rental_web_status(p_id uuid) returns jsonb language sql stable security definer set search_path = '' as $q$
  select jsonb_build_object('paid', r.stripe_session is not null, 'what', i.name, 'from', r.starts_on, 'to', r.ends_on, 'deposit', r.deposit_thb)
  from __P__.rentals r join __P__.rental_items i on i.id = r.item_id where r.id = p_id and r.web;
$q$;
$f$;

  revoke all on function __P__.rental_web_order(jsonb), __Q__.rental_web_paid(uuid, text, int, text) from public, anon, authenticated;
  grant execute on function __P__.rental_web_order(jsonb) to service_role;
  grant execute on function __P__.rental_web_list(date, date), __P__.rental_web_status(uuid) to anon, authenticated;
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005701, 10, 'patch', 'rentals_web:1005701', $TPL$do $p$
declare s text; f regprocedure := to_regprocedure('__P__.stripe_record(text,text,uuid,integer,text)');
begin
  if f is null or to_regprocedure('__Q__.rental_web_paid(uuid,text,integer,text)') is null then raise notice 'stripe_record or rentals not here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('rental_web_paid' in s) > 0 then return; end if;
  if position('elsif p_kind = ''webpkg'' then' in s) = 0 then raise notice 'stripe_record is a different version, skipped'; return; end if;
  execute replace(s, 'elsif p_kind = ''webpkg'' then', 'elsif p_kind = ''rental'' then
    perform __Q__.rental_web_paid(p_id, p_session, p_amount, p_method);
  elsif p_kind = ''webpkg'' then');
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'rentals_web:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
