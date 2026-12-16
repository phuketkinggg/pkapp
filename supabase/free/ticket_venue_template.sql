insert into mf.template (ord, phase, kind, name, sql) values (309401, 3, 'patch', 'ticket_venue:309401', $TPL$alter table __P__.ticket_events add column if not exists sales jsonb not null default '{}'::jsonb;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309402, 3, 'patch', 'ticket_venue:309402', $TPL$alter table __P__.ticket_orders add column if not exists sent_at timestamptz;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409401, 4, 'patch', 'ticket_venue:409401', $TPL$create or replace function __P__.ticket_desk_order(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $f$
declare e __P__.ticket_events; t jsonb; d date; q int; nm text := btrim(coalesce(p->>'name', '')); em text := lower(btrim(coalesce(p->>'email', '')));
  ph text := nullif(left(btrim(coalesce(p->>'phone', '')), 30), ''); m text := coalesce(nullif(p->>'method', ''), 'cash'); amt int; cid uuid; oid uuid; v uuid;
begin
  if not __Q__.ticket_staff() then raise exception 'Not allowed.'; end if;
  select * into e from __P__.ticket_events where id = (p->>'event_id')::uuid;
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
  select id into cid from __P__.customers where (em <> '' and lower(email) = em) or (ph is not null and phone = ph) order by created_at desc limit 1;
  if cid is null then insert into __P__.customers (name, email, phone, lead_source) values (nm, nullif(em, ''), ph, 'Walk-in') returning id into cid; end if;
  insert into __P__.ticket_orders (event_id, type, on_date, qty, unit_thb, price_thb, cost_thb, customer_id, guest_name, email, phone, note, status, web, paid_at, created_by)
    values (e.id, t->>'name', d, q, (t->>'price')::int, amt, coalesce((t->>'cost')::int, 0) * q, cid, nm, nullif(em, ''), ph,
      nullif(left(btrim(coalesce(p->>'note', '')), 300), ''), 'paid', false, now(), auth.uid())
    returning id into oid;
  if amt > 0 then v := __Q__.pay_insert(cid, null, null, null, amt, m, null, 'Tickets: ' || e.name || ', ' || (t->>'name') || ' x ' || q); end if;
  return jsonb_build_object('id', oid);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201401, 11, 'patch', 'ticket_venue:1201401', $TPL$revoke all on function __P__.ticket_desk_order(jsonb) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201402, 11, 'patch', 'ticket_venue:1201402', $TPL$grant execute on function __P__.ticket_desk_order(jsonb) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'ticket_venue:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
