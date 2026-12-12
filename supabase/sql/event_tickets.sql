-- Event tickets (feature tickets, off by default): sell tickets to outside events on your website, for example a stadium's fight nights,
-- a show or a tour. Each event has the nights it runs and its ticket types with your price and what you pay the venue.
-- Customers pick the night, the ticket and how many, and pay by card (or PromptPay) through Stripe. Once paid the customer is found or added,
-- the money is in the money taken and the desk gets a notice to reserve the seats with the venue. Tickets, in the app, shows what to reserve,
-- what is coming up and what you owe each venue.
create table if not exists public.ticket_events (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  venue text,
  about text,
  photo_url text,
  nights jsonb not null default '[]'::jsonb,   -- [{"day":0,"name":"Knockout night","time":"7 to 9 pm"}], day 0 is Monday. Empty: every night
  types jsonb not null default '[]'::jsonb,    -- [{"name":"Ringside","price":2500,"cost":2250,"note":"Closest to the ring"}]
  min_days int not null default 1,             -- book at least this many days ahead (0: the same day)
  max_qty int not null default 10,
  sort int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create table if not exists public.ticket_orders (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.ticket_events(id),
  type text not null,
  on_date date not null,
  qty int not null default 1 check (qty between 1 and 50),
  unit_thb int not null default 0,
  price_thb int not null default 0,
  cost_thb int not null default 0,
  customer_id uuid references public.customers(id) on delete set null,
  guest_name text,
  email text,
  phone text,
  note text,
  status text not null default 'hold' check (status in ('hold','paid','reserved','done','cancelled')),
  web boolean not null default false,
  stripe_session text,
  paid_at timestamptz,
  reserved_at timestamptz,
  venue_ref text,
  venue_paid_at timestamptz,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists ticket_orders_date on public.ticket_orders (on_date);
alter table public.ticket_events enable row level security;
alter table public.ticket_orders enable row level security;

create or replace function private.ticket_staff() returns boolean language sql stable security definer set search_path = '' as $f$
  select coalesce(private.staff_role() in ('manager','admin','front_desk','resort'), false)
$f$;
drop policy if exists ticket_events_rw on public.ticket_events;
create policy ticket_events_rw on public.ticket_events for all to authenticated using (private.ticket_staff()) with check (private.ticket_staff());
drop policy if exists ticket_orders_rw on public.ticket_orders;
create policy ticket_orders_rw on public.ticket_orders for all to authenticated using (private.ticket_staff()) with check (private.ticket_staff());
grant select, insert, update on public.ticket_events, public.ticket_orders to authenticated;

-- the website: events on sale with their nights and ticket prices (never what you pay the venue)
create or replace function public.ticket_web_list() returns jsonb language plpgsql stable security definer set search_path = '' as $q$
begin
  if not private.feature('tickets', false) then return jsonb_build_object('on', false); end if;
  return jsonb_build_object('on', true, 'today', private.bkk_today(), 'events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name, 'venue', e.venue, 'about', e.about, 'photo', e.photo_url,
      'nights', e.nights, 'min_days', e.min_days, 'max_qty', e.max_qty,
      'types', coalesce((select jsonb_agg(jsonb_build_object('name', t->>'name', 'price', (t->>'price')::int, 'note', t->>'note')) from jsonb_array_elements(e.types) t where coalesce((t->>'price')::int, 0) >= 20), '[]'::jsonb))
      order by e.sort, e.name) from public.ticket_events e where e.active and jsonb_array_length(e.types) > 0), '[]'::jsonb));
end $q$;

-- an order from the website (called by the buy function with full rights): held while they pay
create or replace function public.ticket_web_order(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $q$
declare e public.ticket_events; t jsonb; d date; q int; nm text := btrim(coalesce(p->>'name','')); em text := lower(btrim(coalesce(p->>'email',''))); oid uuid; nt jsonb; what text;
begin
  if not private.feature('tickets', false) then raise exception 'Tickets cannot be bought online right now. WhatsApp us.'; end if;
  begin select * into e from public.ticket_events where id = (p->>'event_id')::uuid and active; exception when others then e := null; end;
  if e.id is null then raise exception 'Choose an event.'; end if;
  select x into t from jsonb_array_elements(e.types) x where x->>'name' = p->>'type' limit 1;
  if t is null or coalesce((t->>'price')::int, 0) < 20 then raise exception 'Choose a ticket.'; end if;
  begin d := (p->>'date')::date; exception when others then raise exception 'Choose the night.'; end;
  if d is null then raise exception 'Choose the night.'; end if;
  if d < private.bkk_today() + e.min_days then raise exception 'That night is too soon to book online. WhatsApp us and we will try.'; end if;
  if d > private.bkk_today() + 180 then raise exception 'Choose a night within the next 6 months.'; end if;
  if jsonb_array_length(e.nights) > 0 then
    select x into nt from jsonb_array_elements(e.nights) x where (x->>'day')::int = (extract(isodow from d)::int - 1) limit 1;
    if nt is null then raise exception 'There is no event that night. Choose another night.'; end if;
  end if;
  if coalesce(p->>'qty','') !~ '^\d{1,2}$' or (p->>'qty')::int < 1 then raise exception 'Choose how many tickets.'; end if;
  q := (p->>'qty')::int;
  if q > e.max_qty then raise exception 'For more than % tickets, WhatsApp us.', e.max_qty; end if;
  if char_length(nm) < 2 then raise exception 'Type your full name.'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Type your email.'; end if;
  if (select count(*) from public.ticket_orders where web and created_at > now() - interval '1 hour') > 50 then raise exception 'Too many orders right now. WhatsApp us.'; end if;
  insert into public.ticket_orders (event_id, type, on_date, qty, unit_thb, price_thb, cost_thb, guest_name, email, phone, note, web, created_by)
    values (e.id, t->>'name', d, q, (t->>'price')::int, (t->>'price')::int * q, coalesce((t->>'cost')::int, 0) * q, nm, em,
      nullif(left(btrim(coalesce(p->>'phone','')), 30), ''), nullif(left(btrim(coalesce(p->>'note','')), 300), ''), true, null)
    returning id into oid;
  what := e.name || ', ' || (t->>'name') || ' x ' || q || ', ' || to_char(d, 'FMDy FMDD Mon YYYY');
  return jsonb_build_object('id', oid, 'amount', (t->>'price')::int * q, 'what', what, 'email', em);
end $q$;

-- paid (from stripe_record): the customer found or added, the money in, a notice for the desk to reserve the seats
create or replace function private.ticket_web_paid(p_id uuid, p_session text, p_amount int, p_method text) returns void language plpgsql security definer set search_path = '' as $q$
declare o public.ticket_orders; e public.ticket_events; cid uuid; v uuid;
begin
  select * into o from public.ticket_orders where id = p_id for update;
  if o.id is null then return; end if;
  select * into e from public.ticket_events where id = o.event_id;
  cid := o.customer_id;
  if cid is null then
    select id into cid from public.customers where o.email is not null and lower(email) = o.email order by created_at desc limit 1;
    if cid is null then insert into public.customers (name, email, phone, lead_source) values (coalesce(o.guest_name, 'Ticket buyer'), o.email, o.phone, 'Website') returning id into cid; end if;
  end if;
  update public.ticket_orders set customer_id = cid, stripe_session = p_session, paid_at = now(), status = case when status in ('hold','cancelled') then 'paid' else status end where id = o.id;
  v := private.pay_insert(cid, null, null, null, p_amount, coalesce(p_method, 'stripe'), null, 'Tickets paid online: ' || e.name || ', ' || o.type || ' x ' || o.qty);
  update public.payments set stripe_session = p_session where id = v;
  insert into public.notices (kind, customer_id, ref_id, title, detail)
    values ('package', cid, o.id, 'Tickets to reserve: ' || coalesce(o.guest_name, 'a customer') || ', ' || e.name,
      o.type || ' x ' || o.qty || ' for ' || to_char(o.on_date, 'FMDy FMDD Mon') || ', ' || to_char(p_amount, 'FM999,999,990') || ' THB paid online. Reserve the seats with the venue, then mark them reserved in Tickets.' || coalesce(' Phone: ' || o.phone || '.', ''));
end $q$;

-- after paying, the website asks if it went through
create or replace function public.ticket_web_status(p_id uuid) returns jsonb language sql stable security definer set search_path = '' as $q$
  select jsonb_build_object('paid', o.paid_at is not null, 'what', e.name, 'type', o.type, 'qty', o.qty, 'date', o.on_date)
  from public.ticket_orders o join public.ticket_events e on e.id = o.event_id where o.id = p_id and o.web;
$q$;

revoke all on function public.ticket_web_order(jsonb), private.ticket_web_paid(uuid, text, int, text) from public, anon, authenticated;
grant execute on function public.ticket_web_order(jsonb) to service_role;
grant execute on function public.ticket_web_list(), public.ticket_web_status(uuid) to anon, authenticated;

-- card payments: paid tickets go to ticket_web_paid
do $p$
declare s text; f regprocedure := to_regprocedure('public.stripe_record(text,text,uuid,integer,text)');
begin
  if f is null then raise notice 'stripe_record not here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('ticket_web_paid' in s) > 0 then return; end if;
  if position('elsif p_kind = ''webpkg'' then' in s) = 0 then raise notice 'stripe_record is a different version, skipped'; return; end if;
  execute replace(s, 'elsif p_kind = ''webpkg'' then', 'elsif p_kind = ''ticket'' then
    perform private.ticket_web_paid(p_id, p_session, p_amount, p_method);
  elsif p_kind = ''webpkg'' then');
  if position('ticket_web_paid' in pg_get_functiondef(f)) = 0 then raise exception 'stripe_record patch did not apply'; end if;
end $p$;

notify pgrst, 'reload schema';
