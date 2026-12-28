-- Tours and tickets (feature tickets): sell tours, shows and trips at the desk as well as event tickets.
-- Each event (a tour) gets a category and a max discount: staff can take off at most that much from the price.
-- Each order records who sold it and a commission that only a manager or admin sets, and when it was paid.
do $$ begin
  if to_regclass('public.ticket_events') is null then raise notice 'no tickets here, skipped'; return; end if;
  alter table public.ticket_events add column if not exists category text;
  alter table public.ticket_events add column if not exists max_disc int not null default 0;
  alter table public.ticket_orders add column if not exists sold_by uuid references public.staff(id) on delete set null;
  alter table public.ticket_orders add column if not exists commission_thb int;
  alter table public.ticket_orders add column if not exists commission_paid_at timestamptz;
end $$;

-- only a manager or admin changes who sold it or the commission
create or replace function private.ticket_comm_guard() returns trigger language plpgsql security definer set search_path to '' as $f$
begin
  if (new.commission_thb is distinct from old.commission_thb or new.commission_paid_at is distinct from old.commission_paid_at or new.sold_by is distinct from old.sold_by)
     and coalesce(private.staff_role(), '') not in ('manager', 'admin') and auth.uid() is not null then
    raise exception 'Only a manager can change who sold it or the commission.';
  end if;
  return new;
end $f$;
do $$ begin
  if to_regclass('public.ticket_orders') is null then return; end if;
  drop trigger if exists ticket_comm_guard on public.ticket_orders;
  create trigger ticket_comm_guard before update on public.ticket_orders for each row execute function private.ticket_comm_guard();
end $$;

-- a sale at the desk: price no lower than the max discount allows, who sold it, and (managers only) the commission
do $$ begin
  if to_regclass('public.ticket_events') is null then return; end if;
  execute $x$
create or replace function public.ticket_desk_order(p jsonb) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare e public.ticket_events; t jsonb; d date; q int; nm text := btrim(coalesce(p->>'name', '')); em text := lower(btrim(coalesce(p->>'email', '')));
  ph text := nullif(left(btrim(coalesce(p->>'phone', '')), 30), ''); m text := coalesce(nullif(p->>'method', ''), 'cash'); amt int; cid uuid; oid uuid; v uuid;
  lowest int; seller uuid; comm int; mgr boolean := coalesce(private.staff_role(), '') in ('manager', 'admin');
begin
  if not private.ticket_staff() then raise exception 'Not allowed.'; end if;
  select * into e from public.ticket_events where id = (p->>'event_id')::uuid;
  if e.id is null then raise exception 'Choose a tour or event.'; end if;
  select x into t from jsonb_array_elements(e.types) x where x->>'name' = p->>'type' limit 1;
  if t is null then raise exception 'Choose a ticket.'; end if;
  begin d := (p->>'date')::date; exception when others then d := null; end;
  if d is null then raise exception 'Choose the date.'; end if;
  if coalesce(p->>'qty', '') !~ '^\d{1,2}$' or (p->>'qty')::int < 1 then raise exception 'Choose how many.'; end if;
  q := (p->>'qty')::int;
  if char_length(nm) < 2 then raise exception 'Type the customer''s name.'; end if;
  if m not in ('cash', 'transfer', 'card', 'qr') then m := 'cash'; end if;
  amt := coalesce(nullif(p->>'price', '')::int, (t->>'price')::int * q);
  lowest := round((t->>'price')::int * q * (100 - greatest(0, least(90, coalesce(e.max_disc, 0)))) / 100.0);
  if amt < lowest then raise exception 'That is more than the most you can take off (% percent). The lowest price is % THB.', coalesce(e.max_disc, 0), lowest; end if;
  begin seller := nullif(p->>'sold_by', '')::uuid; exception when others then seller := null; end;
  if seller is null or not exists (select 1 from public.staff s where s.id = seller) then select s.id into seller from public.staff s where s.user_id = auth.uid() limit 1; end if;
  if mgr and coalesce(p->>'commission', '') ~ '^\d{1,7}$' then comm := (p->>'commission')::int; end if;
  select id into cid from public.customers where (em <> '' and lower(email) = em) or (ph is not null and phone = ph) order by created_at desc limit 1;
  if cid is null then insert into public.customers (name, email, phone, lead_source) values (nm, nullif(em, ''), ph, 'Walk-in') returning id into cid; end if;
  insert into public.ticket_orders (event_id, type, on_date, qty, unit_thb, price_thb, cost_thb, customer_id, guest_name, email, phone, note, status, web, paid_at, created_by, sold_by, commission_thb)
    values (e.id, t->>'name', d, q, (t->>'price')::int, amt, coalesce((t->>'cost')::int, 0) * q, cid, nm, nullif(em, ''), ph,
      nullif(left(btrim(coalesce(p->>'note', '')), 300), ''), 'paid', false, now(), auth.uid(), seller, comm)
    returning id into oid;
  if amt > 0 then v := private.pay_insert(cid, null, null, null, amt, m, null, 'Tours and tickets: ' || e.name || ', ' || (t->>'name') || ' x ' || q); end if;
  return jsonb_build_object('id', oid);
end $f$;
$x$;
end $$;
notify pgrst, 'reload schema';
