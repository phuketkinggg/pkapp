insert into mf.template (ord, phase, kind, name, sql) values (1008902, 10, 'patch', 'bill_rentals:1008902', $TPL$do $p$
declare f text; g text;
begin
  if to_regclass('__P__.rentals') is null then raise notice 'no rentals here, skipped'; return; end if;

  -- what is still to pay on one rental (deposits are not rent)
  execute $q$
create or replace function __Q__.rental_due(p_rental uuid) returns integer language sql stable security definer set search_path = '' as $s$
  select greatest(0, coalesce(r.price_thb, 0) - coalesce((select sum(amount_thb) from __P__.payments p
    where p.rental_id = r.id and not coalesce(p.voided, false) and coalesce(p.note, '') not like 'Rental deposit%'), 0))::int
  from __P__.rentals r where r.id = p_rental and r.status <> 'cancelled'
$s$;$q$;
  revoke all on function __Q__.rental_due(uuid) from public, anon, authenticated;

  -- the desk's list of rentals not paid yet, for the bills
  execute $q$
create or replace function __P__.bill_rentals() returns jsonb language sql stable security definer set search_path = '' as $s$
  select case when __Q__.is_desk() or __Q__.rental_staff() then coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'customer_id', r.customer_id, 'stay_id', r.stay_id,
      'item', it.name || coalesce(' ' || it.plate, ''), 'from', r.starts_on, 'to', r.ends_on, 'status', r.status, 'price', r.price_thb, 'owe', __Q__.rental_due(r.id)) order by r.starts_on), '[]'::jsonb) else '[]'::jsonb end
  from __P__.rentals r join __P__.rental_items it on it.id = r.item_id
  where r.status <> 'cancelled' and r.customer_id is not null and r.price_thb > 0 and __Q__.rental_due(r.id) > 0
$s$;$q$;
  revoke all on function __P__.bill_rentals() from public, anon;
  grant execute on function __P__.bill_rentals() to authenticated;

  -- what a customer owes includes rentals
  f := pg_get_functiondef('__Q__.customer_owes(uuid)'::regprocedure);
  if position('rental_due' in f) = 0 then
    g := replace(f, 'and s.status in (''booked'',''in'') and not s.settled),0))::int',
      'and s.status in (''booked'',''in'') and not s.settled),0)' || chr(10) ||
      '        + coalesce((select sum(__Q__.rental_due(r.id)) from __P__.rentals r where r.customer_id = p_customer and r.status <> ''cancelled'' and r.price_thb > 0),0))::int');
    if g = f then raise notice 'customer_owes is an older version, rentals skipped'; else execute g; end if;
  end if;

  -- paying the bill pays rentals too, after packages and privates, before the room
  select pg_get_functiondef(p.oid) into f from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = '__Q__' and p.proname = 'allocate_customer';
  if f is not null and position('rental_due' in f) = 0 then
    g := replace(f, '  for r in select s.id, __Q__.stay_due(s.id) as owe from __P__.stays s',
      '  for r in select x.id, __Q__.rental_due(x.id) as owe, it.name || coalesce('' '' || it.plate, '''') as nm from __P__.rentals x join __P__.rental_items it on it.id = x.item_id' || chr(10) ||
      '           where x.customer_id = p_customer and x.status <> ''cancelled'' and x.price_thb > 0 and __Q__.rental_due(x.id) > 0 order by x.starts_on loop' || chr(10) ||
      '    exit when left_ <= 0;' || chr(10) ||
      '    owe := least(r.owe, left_);' || chr(10) ||
      '    v := __Q__.pay_insert(p_customer, null, null, null, owe, p_method, null, ''Rental: '' || r.nm);' || chr(10) ||
      '    update __P__.payments set rental_id = r.id where id = v;' || chr(10) ||
      '    if p_session is not null then update __P__.payments set stripe_session = p_session where id = v; end if;' || chr(10) ||
      '    left_ := left_ - owe;' || chr(10) ||
      '  end loop;' || chr(10) ||
      '  for r in select s.id, __Q__.stay_due(s.id) as owe from __P__.stays s');
    if g = f then raise notice 'allocate_customer is an older version, rentals skipped'; else execute g;
      select pg_get_functiondef(p.oid) into f from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = '__Q__' and p.proname = 'allocate_customer';
      if position('rental_due' in f) = 0 then raise exception 'allocate_customer rental patch did not apply'; end if; end if;
  end if;
end $p$;$TPL$);
