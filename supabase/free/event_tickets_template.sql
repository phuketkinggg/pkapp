delete from mf.template where name like 'event_tickets:%';
insert into mf.template (ord, phase, kind, name, sql) values (307801, 3, 'patch', 'event_tickets:307801', $TPL$create table if not exists __P__.ticket_events (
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
);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (307802, 3, 'patch', 'event_tickets:307802', $TPL$create table if not exists __P__.ticket_orders (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references __P__.ticket_events(id),
  type text not null,
  on_date date not null,
  qty int not null default 1 check (qty between 1 and 50),
  unit_thb int not null default 0,
  price_thb int not null default 0,
  cost_thb int not null default 0,
  customer_id uuid references __P__.customers(id) on delete set null,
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
);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006703, 10, 'patch', 'event_tickets:1006703', $TPL$create index if not exists ticket_orders_date on __P__.ticket_orders (on_date);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (307803, 3, 'patch', 'event_tickets:307803', $TPL$alter table __P__.ticket_events enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (307804, 3, 'patch', 'event_tickets:307804', $TPL$alter table __P__.ticket_orders enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408001, 4, 'patch', 'event_tickets:408001', $TPL$create or replace function __Q__.ticket_staff() returns boolean language sql stable security definer set search_path = '' as $f$
  select coalesce(__Q__.staff_role() in ('manager','admin','front_desk','resort'), false)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006704, 10, 'patch', 'event_tickets:1006704', $TPL$drop policy if exists ticket_events_rw on __P__.ticket_events;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006705, 10, 'patch', 'event_tickets:1006705', $TPL$create policy ticket_events_rw on __P__.ticket_events for all to authenticated using (__Q__.ticket_staff()) with check (__Q__.ticket_staff());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006706, 10, 'patch', 'event_tickets:1006706', $TPL$drop policy if exists ticket_orders_rw on __P__.ticket_orders;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006707, 10, 'patch', 'event_tickets:1006707', $TPL$create policy ticket_orders_rw on __P__.ticket_orders for all to authenticated using (__Q__.ticket_staff()) with check (__Q__.ticket_staff());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200191, 11, 'patch', 'event_tickets:1200191', $TPL$grant select, insert, update on __P__.ticket_events, __P__.ticket_orders to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408002, 4, 'patch', 'event_tickets:408002', $TPL$create or replace function __P__.ticket_web_list() returns jsonb language plpgsql stable security definer set search_path = '' as $q$
begin
  if not __Q__.feature('tickets', false) then return jsonb_build_object('on', false); end if;
  return jsonb_build_object('on', true, 'today', __Q__.bkk_today(), 'events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name, 'venue', e.venue, 'about', e.about, 'photo', e.photo_url,
      'nights', e.nights, 'min_days', e.min_days, 'max_qty', e.max_qty,
      'types', coalesce((select jsonb_agg(jsonb_build_object('name', t->>'name', 'price', (t->>'price')::int, 'note', t->>'note')) from jsonb_array_elements(e.types) t where coalesce((t->>'price')::int, 0) >= 20), '[]'::jsonb))
      order by e.sort, e.name) from __P__.ticket_events e where e.active and jsonb_array_length(e.types) > 0), '[]'::jsonb));
end $q$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408003, 4, 'patch', 'event_tickets:408003', $TPL$create or replace function __P__.ticket_web_order(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $q$
declare e __P__.ticket_events; t jsonb; d date; q int; nm text := btrim(coalesce(p->>'name','')); em text := lower(btrim(coalesce(p->>'email',''))); oid uuid; nt jsonb; what text;
begin
  if not __Q__.feature('tickets', false) then raise exception 'Tickets cannot be bought online right now. WhatsApp us.'; end if;
  begin select * into e from __P__.ticket_events where id = (p->>'event_id')::uuid and active; exception when others then e := null; end;
  if e.id is null then raise exception 'Choose an event.'; end if;
  select x into t from jsonb_array_elements(e.types) x where x->>'name' = p->>'type' limit 1;
  if t is null or coalesce((t->>'price')::int, 0) < 20 then raise exception 'Choose a ticket.'; end if;
  begin d := (p->>'date')::date; exception when others then raise exception 'Choose the night.'; end;
  if d is null then raise exception 'Choose the night.'; end if;
  if d < __Q__.bkk_today() + e.min_days then raise exception 'That night is too soon to book online. WhatsApp us and we will try.'; end if;
  if d > __Q__.bkk_today() + 180 then raise exception 'Choose a night within the next 6 months.'; end if;
  if jsonb_array_length(e.nights) > 0 then
    select x into nt from jsonb_array_elements(e.nights) x where (x->>'day')::int = (extract(isodow from d)::int - 1) limit 1;
    if nt is null then raise exception 'There is no event that night. Choose another night.'; end if;
  end if;
  if coalesce(p->>'qty','') !~ '^\d{1,2}$' or (p->>'qty')::int < 1 then raise exception 'Choose how many tickets.'; end if;
  q := (p->>'qty')::int;
  if q > e.max_qty then raise exception 'For more than % tickets, WhatsApp us.', e.max_qty; end if;
  if char_length(nm) < 2 then raise exception 'Type your full name.'; end if;
  if em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Type your email.'; end if;
  if (select count(*) from __P__.ticket_orders where web and created_at > now() - interval '1 hour') > 50 then raise exception 'Too many orders right now. WhatsApp us.'; end if;
  insert into __P__.ticket_orders (event_id, type, on_date, qty, unit_thb, price_thb, cost_thb, guest_name, email, phone, note, web, created_by)
    values (e.id, t->>'name', d, q, (t->>'price')::int, (t->>'price')::int * q, coalesce((t->>'cost')::int, 0) * q, nm, em,
      nullif(left(btrim(coalesce(p->>'phone','')), 30), ''), nullif(left(btrim(coalesce(p->>'note','')), 300), ''), true, null)
    returning id into oid;
  what := e.name || ', ' || (t->>'name') || ' x ' || q || ', ' || to_char(d, 'FMDy FMDD Mon YYYY');
  return jsonb_build_object('id', oid, 'amount', (t->>'price')::int * q, 'what', what, 'email', em);
end $q$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408004, 4, 'patch', 'event_tickets:408004', $TPL$create or replace function __Q__.ticket_web_paid(p_id uuid, p_session text, p_amount int, p_method text) returns void language plpgsql security definer set search_path = '' as $q$
declare o __P__.ticket_orders; e __P__.ticket_events; cid uuid; v uuid;
begin
  select * into o from __P__.ticket_orders where id = p_id for update;
  if o.id is null then return; end if;
  select * into e from __P__.ticket_events where id = o.event_id;
  cid := o.customer_id;
  if cid is null then
    select id into cid from __P__.customers where o.email is not null and lower(email) = o.email order by created_at desc limit 1;
    if cid is null then insert into __P__.customers (name, email, phone, lead_source) values (coalesce(o.guest_name, 'Ticket buyer'), o.email, o.phone, 'Website') returning id into cid; end if;
  end if;
  update __P__.ticket_orders set customer_id = cid, stripe_session = p_session, paid_at = now(), status = case when status in ('hold','cancelled') then 'paid' else status end where id = o.id;
  v := __Q__.pay_insert(cid, null, null, null, p_amount, coalesce(p_method, 'stripe'), null, 'Tickets paid online: ' || e.name || ', ' || o.type || ' x ' || o.qty);
  update __P__.payments set stripe_session = p_session where id = v;
  insert into __P__.notices (kind, customer_id, ref_id, title, detail)
    values ('package', cid, o.id, 'Tickets to reserve: ' || coalesce(o.guest_name, 'a customer') || ', ' || e.name,
      o.type || ' x ' || o.qty || ' for ' || to_char(o.on_date, 'FMDy FMDD Mon') || ', ' || to_char(p_amount, 'FM999,999,990') || ' THB paid online. Reserve the seats with the venue, then mark them reserved in Tickets.' || coalesce(' Phone: ' || o.phone || '.', ''));
end $q$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408005, 4, 'patch', 'event_tickets:408005', $TPL$create or replace function __P__.ticket_web_status(p_id uuid) returns jsonb language sql stable security definer set search_path = '' as $q$
  select jsonb_build_object('paid', o.paid_at is not null, 'what', e.name, 'type', o.type, 'qty', o.qty, 'date', o.on_date)
  from __P__.ticket_orders o join __P__.ticket_events e on e.id = o.event_id where o.id = p_id and o.web;
$q$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200192, 11, 'patch', 'event_tickets:1200192', $TPL$revoke all on function __P__.ticket_web_order(jsonb), __Q__.ticket_web_paid(uuid, text, int, text) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200193, 11, 'patch', 'event_tickets:1200193', $TPL$grant execute on function __P__.ticket_web_order(jsonb) to service_role;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200194, 11, 'patch', 'event_tickets:1200194', $TPL$grant execute on function __P__.ticket_web_list(), __P__.ticket_web_status(uuid) to anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006708, 10, 'patch', 'event_tickets:1006708', $TPL$do $p$
declare s text; f regprocedure := to_regprocedure('__P__.stripe_record(text,text,uuid,integer,text)');
begin
  if f is null then raise notice 'stripe_record not here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('ticket_web_paid' in s) > 0 then return; end if;
  if position('elsif p_kind = ''webpkg'' then' in s) = 0 then raise notice 'stripe_record is a different version, skipped'; return; end if;
  execute replace(s, 'elsif p_kind = ''webpkg'' then', 'elsif p_kind = ''ticket'' then
    perform __Q__.ticket_web_paid(p_id, p_session, p_amount, p_method);
  elsif p_kind = ''webpkg'' then');
  if position('ticket_web_paid' in pg_get_functiondef(f)) = 0 then raise exception 'stripe_record patch did not apply'; end if;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'event_tickets:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
