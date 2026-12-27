-- AI books privates from chats (feature ai_book): when a customer asks for a private on WhatsApp, Instagram or Facebook,
-- the AI reply sees the free private times, and when the customer picks a free time it saves a booking to confirm.
-- The booking waits on Today with the customer's name, email, phone, the time and a free coach (shared fairly).
-- One tap on Book it: the customer is found or added, the private is booked with the coach, and the customer gets a WhatsApp message.

create table if not exists public.ai_bookings (
  id uuid primary key default gen_random_uuid(),
  chat_id uuid references public.chats(id) on delete cascade,
  status text not null default 'waiting',
  name text, email text, phone text,
  date date, start_time time, minutes int not null default 60, people int not null default 1,
  coach_id uuid references public.staff(id) on delete set null,
  customer_id uuid references public.customers(id) on delete set null,
  private_id uuid references public.privates(id) on delete set null,
  ask text, note text, error text,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  decided_by uuid, decided_at timestamptz);
alter table public.ai_bookings enable row level security;
create index if not exists ai_bookings_waiting on public.ai_bookings (status, created_at desc);

-- coaches who take "any free coach" privates, free at a time, fairest first (fewest privates that month, own higher rate last)
create or replace function private.ai_book_coaches(p_date date, p_time time, p_minutes int default 60) returns setof uuid
language sql stable security definer set search_path to '' as $f$
  select s.id from public.staff s
  where (s.role = 'coach' or s.also_coach) and s.active and not coalesce(s.privates_off, false) and coalesce(s.privates_any, true)
    and (exists (select 1 from public.coach_hours h where h.staff_id = s.id) or not exists (select 1 from public.coach_hours))
    and to_char(p_time, 'HH24:MI') = any (private.coach_free_times(s.id, p_date, coalesce(p_minutes, 60), null))
  order by (s.private_rate_thb is not null),
    case when private.feature('private_fair_coach', true) then (select count(*) from public.privates p where coalesce(p.coach_id, p.preferred_coach_id) = s.id
      and p.status <> 'cancelled' and p.date >= date_trunc('month', p_date)::date and p.date < (date_trunc('month', p_date) + interval '1 month')::date) else 0 end,
    case when private.feature('private_fair_coach', true) then 0 else random() end, s.name
$f$;

-- what the AI needs to talk about privates: free times for the next days and this chat's booking waiting
create or replace function public.ai_book_ctx(p_chat uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare t date := private.bkk_today(); nowt time := (now() at time zone private.tz())::time; c public.chats; cu public.customers;
  v_days int := 7; v_min int := 60; v_price int;
begin
  if not private.feature('ai_book', false) then return jsonb_build_object('on', false); end if;
  select * into c from public.chats where id = p_chat;
  if c.customer_id is not null then select * into cu from public.customers where id = c.customer_id; end if;
  select private.addon_for(b.price_thb, b.price_local_thb, cu.price_group) into v_price from public.booking_sources b where lower(b.name) = 'direct' order by b.name limit 1;
  return jsonb_build_object('on', true, 'minutes', v_min, 'price', v_price,
    'customer', case when cu.id is not null then jsonb_build_object('name', cu.name, 'email', cu.email, 'phone', cu.phone) end,
    'waiting', (select to_jsonb(b) - 'chat_id' from public.ai_bookings b where b.chat_id = p_chat and b.status = 'waiting' order by b.created_at desc limit 1),
    'free', (select coalesce(jsonb_agg(jsonb_build_object('date', d::date, 'times', x.times) order by d), '[]'::jsonb)
      from generate_series(t, t + (v_days - 1), interval '1 day') d
      cross join lateral (select coalesce(jsonb_agg(tm order by tm), '[]'::jsonb) times from (
        select distinct tm from public.staff s, unnest(private.coach_free_times(s.id, d::date, v_min, null)) tm
        where (s.role = 'coach' or s.also_coach) and s.active and not coalesce(s.privates_off, false) and coalesce(s.privates_any, true)
          and (exists (select 1 from public.coach_hours h where h.staff_id = s.id) or not exists (select 1 from public.coach_hours))
          and (d::date > t or tm::time > nowt + interval '45 minutes')) q) x));
end $f$;

-- the AI saves (or updates) this chat's booking to confirm. Returns ok false with the reason when the time is not free.
create or replace function public.ai_booking_add(p_chat uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare c public.chats; b public.ai_bookings; v_date date; v_time time; v_min int; v_coach uuid; v_cust uuid; v_phone text; v_email text; t date := private.bkk_today();
begin
  if not private.feature('ai_book', false) then return jsonb_build_object('ok', false, 'why', 'off'); end if;
  select * into c from public.chats where id = p_chat;
  if c.id is null then return jsonb_build_object('ok', false, 'why', 'no chat'); end if;
  select * into b from public.ai_bookings where chat_id = p_chat and status = 'waiting' order by created_at desc limit 1;
  begin v_date := coalesce(nullif(p->>'date', '')::date, b.date); v_time := coalesce(nullif(p->>'time', '')::time, b.start_time);
  exception when others then return jsonb_build_object('ok', false, 'why', 'bad date or time'); end;
  if v_date is null or v_time is null then return jsonb_build_object('ok', false, 'why', 'no date or time'); end if;
  if v_date < t or v_date > t + 120 then return jsonb_build_object('ok', false, 'why', 'date out of range'); end if;
  v_min := least(greatest(coalesce(nullif(p->>'minutes', '')::int, b.minutes, 60), 30), 180);
  select x into v_coach from private.ai_book_coaches(v_date, v_time, v_min) x limit 1;
  if v_coach is null then return jsonb_build_object('ok', false, 'why', 'not free'); end if;
  v_phone := coalesce(nullif(btrim(p->>'phone'), ''), b.phone, case when c.kind = 'wa' and c.social_id ~ '^\d{6,}$' then '+' || c.social_id end);
  v_email := lower(coalesce(nullif(btrim(p->>'email'), ''), b.email));
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_email := b.email; end if;
  v_cust := c.customer_id;
  if v_cust is null and v_email is not null then select id into v_cust from public.customers where lower(email) = v_email and not coalesce(is_agency, false) order by created_at limit 1; end if;
  if v_cust is null and v_phone is not null and length(regexp_replace(v_phone, '\D', '', 'g')) >= 8 then
    select id into v_cust from public.customers where regexp_replace(coalesce(phone, ''), '\D', '', 'g') = regexp_replace(v_phone, '\D', '', 'g') and not coalesce(is_agency, false) order by created_at limit 1; end if;
  if b.id is not null then
    update public.ai_bookings set date = v_date, start_time = v_time, minutes = v_min, coach_id = v_coach, customer_id = v_cust,
      name = left(coalesce(nullif(btrim(p->>'name'), ''), name, c.visitor_name), 120), email = v_email, phone = left(v_phone, 30),
      people = least(greatest(coalesce(nullif(p->>'people', '')::int, people, 1), 1), 10),
      ask = left(coalesce(nullif(btrim(p->>'ask'), ''), ask), 600), note = left(coalesce(nullif(btrim(p->>'note'), ''), note), 500), updated_at = now()
      where id = b.id returning * into b;
  else
    insert into public.ai_bookings (chat_id, name, email, phone, date, start_time, minutes, people, coach_id, customer_id, ask, note)
      values (p_chat, left(coalesce(nullif(btrim(p->>'name'), ''), c.visitor_name), 120), v_email, left(v_phone, 30), v_date, v_time, v_min,
        least(greatest(coalesce(nullif(p->>'people', '')::int, 1), 1), 10), v_coach, v_cust, left(p->>'ask', 600), left(nullif(btrim(p->>'note'), ''), 500))
      returning * into b;
  end if;
  return jsonb_build_object('ok', true, 'id', b.id, 'coach', (select name from public.staff where id = v_coach), 'new', b.created_at = b.updated_at);
end $f$;
revoke all on function public.ai_book_ctx(uuid) from public, anon, authenticated;
revoke all on function public.ai_booking_add(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.ai_book_ctx(uuid) to service_role;
grant execute on function public.ai_booking_add(uuid, jsonb) to service_role;

-- bookings waiting on Today, with the coaches free at that time to swap to
create or replace function public.ai_bookings_waiting() returns jsonb
language plpgsql volatile security definer set search_path to '' as $f$
begin
  if not private.feature('ai_book', false) or not exists (select 1 from public.staff s where s.user_id = auth.uid() and s.active and s.role in ('manager','admin','front_desk')) then return '[]'::jsonb; end if;
  update public.ai_bookings set status = 'old' where status = 'waiting' and (date < private.bkk_today() or (date = private.bkk_today() and start_time < (now() at time zone private.tz())::time));
  return coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'chat_id', b.chat_id, 'kind', c.kind, 'who', coalesce(c.visitor_name, b.name), 'name', b.name, 'email', b.email, 'phone', b.phone,
      'date', b.date, 'time', to_char(b.start_time, 'HH24:MI'), 'minutes', b.minutes, 'people', b.people, 'coach_id', b.coach_id, 'customer_id', b.customer_id,
      'customer', (select name from public.customers where id = b.customer_id), 'ask', b.ask, 'note', b.note, 'at', b.updated_at,
      'coaches', (select coalesce(jsonb_agg(x), '[]'::jsonb) from private.ai_book_coaches(b.date, b.start_time, b.minutes) x)) order by b.date, b.start_time)
    from public.ai_bookings b left join public.chats c on c.id = b.chat_id where b.status = 'waiting'), '[]'::jsonb);
end $f$;

-- Book it or No: books the private with the coach, adds or updates the customer, and messages them in the chat
create or replace function public.ai_booking_decide(p_id uuid, p_yes boolean, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare me public.staff; b public.ai_bookings; c public.chats; cu public.customers; v_coach uuid; v_date date; v_time time; v_name text; v_email text; v_phone text;
  v_pack public.purchases%rowtype; v_source uuid; v_price int; v_pid uuid; v_msg text; v_cname text;
begin
  select * into me from public.staff where user_id = auth.uid() and active and role in ('manager','admin','front_desk') limit 1;
  if me.id is null then raise exception 'Only the front desk and managers can do this.'; end if;
  select * into b from public.ai_bookings where id = p_id for update;
  if b.id is null or b.status <> 'waiting' then raise exception 'This booking was already handled.'; end if;
  if not coalesce(p_yes, false) then
    update public.ai_bookings set status = 'declined', decided_by = me.id, decided_at = now(), updated_at = now() where id = b.id;
    return jsonb_build_object('ok', true, 'booked', false, 'chat_id', b.chat_id);
  end if;
  select * into c from public.chats where id = b.chat_id;
  v_coach := coalesce(nullif(p->>'coach_id', '')::uuid, b.coach_id);
  v_date := coalesce(nullif(p->>'date', '')::date, b.date); v_time := coalesce(nullif(p->>'time', '')::time, b.start_time);
  v_name := nullif(btrim(coalesce(p->>'name', b.name, '')), ''); v_email := lower(nullif(btrim(coalesce(p->>'email', b.email, '')), ''));
  v_phone := nullif(btrim(coalesce(p->>'phone', b.phone, '')), '');
  if v_name is null then raise exception 'Type the customer''s name.'; end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'That email does not look right.'; end if;
  if v_coach is null then raise exception 'Choose a coach.'; end if;
  if v_date < private.bkk_today() then raise exception 'That date has already passed.'; end if;
  if private.private_clash(v_coach, v_date, v_time, b.minutes, null) then raise exception 'That coach is not free then any more. Choose another coach or time.'; end if;
  -- the customer: the one already linked, found by email or phone, or a new one
  if b.customer_id is not null then select * into cu from public.customers where id = b.customer_id; end if;
  if cu.id is null and c.customer_id is not null then select * into cu from public.customers where id = c.customer_id; end if;
  if cu.id is null and v_email is not null then select * into cu from public.customers where lower(email) = v_email and not coalesce(is_agency, false) order by created_at limit 1; end if;
  if cu.id is null and v_phone is not null and length(regexp_replace(v_phone, '\D', '', 'g')) >= 8 then
    select * into cu from public.customers where regexp_replace(coalesce(phone, ''), '\D', '', 'g') = regexp_replace(v_phone, '\D', '', 'g') and not coalesce(is_agency, false) order by created_at limit 1; end if;
  if cu.id is null then
    insert into public.customers (name, email, phone, lead_source) values (left(v_name, 120), v_email, left(v_phone, 30), coalesce(case c.kind when 'wa' then 'WhatsApp' when 'ig' then 'Instagram' when 'fb' then 'Facebook' end, 'Chat')) returning * into cu;
  else
    update public.customers set email = coalesce(email, v_email), phone = coalesce(nullif(phone, ''), left(v_phone, 30)) where id = cu.id returning * into cu;
  end if;
  if c.id is not null and c.customer_id is null then update public.chats set customer_id = cu.id where id = c.id; end if;
  -- the private: from a pack of privates they have, or at the direct price, to pay at the desk
  select p2.* into v_pack from public.purchases p2
    where p2.customer_id = cu.id and 'Privates' = any (p2.covers) and p2.visit_limit is not null and not p2.cancelled
      and (p2.paid or not p2.ordered_in_app) and (p2.expires_on is null or p2.expires_on >= v_date)
      and (select count(*) from public.privates x where x.purchase_id = p2.id and x.status <> 'cancelled') + coalesce(p2.used_before, 0) < p2.visit_limit
    order by p2.expires_on nulls last, p2.created_at limit 1;
  if v_pack.id is not null then v_price := round((v_pack.price_thb - v_pack.fee_thb - v_pack.tax_thb)::numeric / v_pack.visit_limit);
  else select bs.id, private.addon_for(bs.price_thb, bs.price_local_thb, cu.price_group) into v_source, v_price from public.booking_sources bs where lower(bs.name) = 'direct' order by bs.name limit 1; end if;
  insert into public.privates (customer_id, coach_id, date, start_time, minutes, source_id, purchase_id, price_thb, coach_pct, status, paid, notes)
    values (cu.id, v_coach, v_date, v_time, b.minutes, v_source, v_pack.id, coalesce(v_price, 0),
      coalesce((select s.commission_pct from public.staff s where s.id = v_coach), 50), 'confirmed', v_pack.id is not null,
      left(concat_ws('. ', 'Booked from ' || case c.kind when 'wa' then 'WhatsApp' when 'ig' then 'Instagram' when 'fb' then 'Facebook' else 'a chat' end,
        case when b.people > 1 then b.people || ' people' end, b.note), 500))
    returning id into v_pid;
  update public.ai_bookings set status = 'booked', private_id = v_pid, customer_id = cu.id, coach_id = v_coach, date = v_date, start_time = v_time,
    name = v_name, email = v_email, phone = v_phone, decided_by = me.id, decided_at = now(), updated_at = now() where id = b.id;
  -- the confirmation, sent in the chat by the person who pressed Book it (WhatsApp, Instagram or Facebook send it on)
  select name into v_cname from public.staff where id = v_coach;
  v_msg := coalesce(nullif(btrim(p->>'message'), ''),
    'You are booked in. Private with ' || coalesce(v_cname, 'our coach') || ' on ' || to_char(v_date, 'FMDay FMDD FMMonth') || ' at ' || to_char(v_time, 'HH24:MI')
    || case when v_pack.id is not null then ', from your pack of privates.' when v_price is not null and v_price > 0 then ', ' || v_price || ' THB, pay at the front desk.' else '.' end
    || ' See you then!');
  if c.id is not null and c.kind in ('wa','ig','fb') and coalesce((p->>'send')::boolean, true) then
    insert into public.chat_messages (chat_id, sender_staff_id, body) values (c.id, me.id, left(v_msg, 2000));
    update public.chats set last_at = now() where id = c.id;
  end if;
  return jsonb_build_object('ok', true, 'booked', true, 'private_id', v_pid, 'customer_id', cu.id, 'chat_id', b.chat_id, 'message', v_msg);
end $f$;
revoke all on function public.ai_booking_decide(uuid, boolean, jsonb) from public, anon;
grant execute on function public.ai_booking_decide(uuid, boolean, jsonb) to authenticated;
revoke all on function public.ai_bookings_waiting() from public, anon;
grant execute on function public.ai_bookings_waiting() to authenticated;
notify pgrst, 'reload schema';
