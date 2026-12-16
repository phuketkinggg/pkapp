-- Tickets (feature tickets): send the reservation to the venue's sales team, and add orders taken at the desk or by message.
-- Each event keeps its sales team contact (sales: name, whatsapp, line, email, and how they know you: agent).
-- An order remembers when the request went to the venue (sent_at).
-- ticket_desk_order: the team adds an order a customer paid at the desk or by transfer; the money is recorded like a website order.

alter table public.ticket_events add column if not exists sales jsonb not null default '{}'::jsonb;
alter table public.ticket_orders add column if not exists sent_at timestamptz;

create or replace function public.ticket_desk_order(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $f$
declare e public.ticket_events; t jsonb; d date; q int; nm text := btrim(coalesce(p->>'name', '')); em text := lower(btrim(coalesce(p->>'email', '')));
  ph text := nullif(left(btrim(coalesce(p->>'phone', '')), 30), ''); m text := coalesce(nullif(p->>'method', ''), 'cash'); amt int; cid uuid; oid uuid; v uuid;
begin
  if not private.ticket_staff() then raise exception 'Not allowed.'; end if;
  select * into e from public.ticket_events where id = (p->>'event_id')::uuid;
  if e.id is null then raise exception 'Choose an event.'; end if;
  select x into t from jsonb_array_elements(e.types) x where x->>'name' = p->>'type' limit 1;
  if t is null then raise exception 'Choose a ticket.'; end if;
  begin d := (p->>'date')::date; exception when others then d := null; end;
  if d is null then raise exception 'Choose the night.'; end if;
  if coalesce(p->>'qty', '') !~ '^\d{1,2}$' or (p->>'qty')::int < 1 then raise exception 'Choose how many tickets.'; end if;
  q := (p->>'qty')::int;
  if char_length(nm) < 2 then raise exception 'Type the customer''s name.'; end if;
  if m not in ('cash', 'transfer', 'card', 'qr') then m := 'cash'; end if;
  amt := coalesce(nullif(p->>'price', '')::int, (t->>'price')::int * q);
  select id into cid from public.customers where (em <> '' and lower(email) = em) or (ph is not null and phone = ph) order by created_at desc limit 1;
  if cid is null then insert into public.customers (name, email, phone, lead_source) values (nm, nullif(em, ''), ph, 'Walk-in') returning id into cid; end if;
  insert into public.ticket_orders (event_id, type, on_date, qty, unit_thb, price_thb, cost_thb, customer_id, guest_name, email, phone, note, status, web, paid_at, created_by)
    values (e.id, t->>'name', d, q, (t->>'price')::int, amt, coalesce((t->>'cost')::int, 0) * q, cid, nm, nullif(em, ''), ph,
      nullif(left(btrim(coalesce(p->>'note', '')), 300), ''), 'paid', false, now(), auth.uid())
    returning id into oid;
  if amt > 0 then v := private.pay_insert(cid, null, null, null, amt, m, null, 'Tickets: ' || e.name || ', ' || (t->>'name') || ' x ' || q); end if;
  return jsonb_build_object('id', oid);
end $f$;
revoke all on function public.ticket_desk_order(jsonb) from public, anon;
grant execute on function public.ticket_desk_order(jsonb) to authenticated;
