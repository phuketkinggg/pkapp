delete from mf.template where name like 'sales_ranking:%';
insert into mf.template (ord, phase, kind, name, sql) values (407701, 4, 'patch', 'sales_ranking:407701', $TPL$create or replace function __P__.sales_ranking(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $f$
declare a timestamptz; b timestamptz; r jsonb := '{}'::jsonb; x jsonb;
begin
  if coalesce(__Q__.staff_role(), '') <> 'manager' then raise exception 'Only the owner or an admin can see this.'; end if;
  if p_to < p_from or p_to - p_from > 800 then raise exception 'Choose up to 800 days.'; end if;
  a := (p_from::timestamp) at time zone __Q__.tz(); b := ((p_to + 1)::timestamp) at time zone __Q__.tz();

  -- packages sold (by the day they were bought)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('name', name, 'n', n, 'total', total) order by total desc, n desc), '[]') into x from (
      select coalesce(nullif(package_name, ''), 'Package') name, count(*) n, coalesce(sum(price_thb), 0) total
      from __P__.purchases where not cancelled and purchased_on between p_from and p_to group by 1) q;
    r := r || jsonb_build_object('packages', x);
  exception when others then r := r || jsonb_build_object('packages', '[]'::jsonb); end;

  -- shop and cafe products (paid or put on a room bill; packages sold at the till are counted under packages)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('name', name, 'n', n, 'total', total, 'shop', shop) order by total desc, n desc), '[]') into x from (
      select i.name, sum(i.qty) n, sum(i.qty * coalesce(i.price_thb, 0)) total, string_agg(distinct l.name, ', ') shop
      from __P__.shop_order_items i join __P__.shop_orders o on o.id = i.order_id
      left join __P__.shop_locations l on l.id = o.location_id
      where o.status in ('paid', 'room') and o.created_at >= a and o.created_at < b and not coalesce(i.removed, false) and i.purchase_id is null
      group by i.name) q;
    r := r || jsonb_build_object('products', x);
  exception when others then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('name', name, 'n', n, 'total', total) order by total desc, n desc), '[]') into x from (
        select i.name, sum(i.qty) n, sum(i.qty * coalesce(i.price_thb, 0)) total
        from __P__.shop_order_items i join __P__.shop_orders o on o.id = i.order_id
        where o.status in ('paid', 'room') and o.created_at >= a and o.created_at < b and i.purchase_id is null group by i.name) q;
      r := r || jsonb_build_object('products', x);
    exception when others then r := r || jsonb_build_object('products', '[]'::jsonb); end;
  end;

  -- privates and spa treatments (booked or done on those days, not cancelled); ones from a pack show 0 THB, their money is in the pack
  begin
    select coalesce(jsonb_agg(jsonb_build_object('name', name, 'n', n, 'total', total) order by n desc, total desc), '[]') into x from (
      select coalesce(s.name, 'Private ' || coalesce(p.minutes, 60) || ' min') name, count(*) n,
        coalesce(sum(case when p.purchase_id is null then p.price_thb else 0 end), 0) total
      from __P__.privates p left join __P__.spa_services s on s.id = p.service_id
      where p.date between p_from and p_to and p.status in ('confirmed', 'done') and p.refunded_at is null group by 1) q;
    r := r || jsonb_build_object('privates', x);
  exception when others then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('name', name, 'n', n, 'total', total) order by n desc), '[]') into x from (
        select 'Private ' || coalesce(p.minutes, 60) || ' min' name, count(*) n, coalesce(sum(case when p.purchase_id is null then p.price_thb else 0 end), 0) total
        from __P__.privates p where p.date between p_from and p_to and p.status in ('confirmed', 'done') group by 1) q;
      r := r || jsonb_build_object('privates', x);
    exception when others then r := r || jsonb_build_object('privates', '[]'::jsonb); end;
  end;

  -- privates by coach
  begin
    select coalesce(jsonb_agg(jsonb_build_object('name', name, 'n', n, 'total', total) order by n desc), '[]') into x from (
      select coalesce(st.name, 'Any coach') name, count(*) n, coalesce(sum(case when p.purchase_id is null then p.price_thb else 0 end), 0) total
      from __P__.privates p left join __P__.staff st on st.id = p.coach_id
      where p.date between p_from and p_to and p.status in ('confirmed', 'done') and p.refunded_at is null and p.service_id is null group by 1) q;
    r := r || jsonb_build_object('coaches', x);
  exception when others then r := r || jsonb_build_object('coaches', '[]'::jsonb); end;

  -- rooms (stays checking in on those days)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('name', name, 'n', n, 'nights', nights, 'total', total) order by nights desc), '[]') into x from (
      select coalesce(rm.name, 'Room') name, count(*) n, sum(s.check_out - s.check_in) nights, coalesce(sum(s.room_price_thb), 0) total
      from __P__.stays s left join __P__.rooms rm on rm.id = s.room_id
      where s.status <> 'cancelled' and s.check_in between p_from and p_to group by 1) q;
    r := r || jsonb_build_object('rooms', x);
  exception when others then r := r || jsonb_build_object('rooms', '[]'::jsonb); end;

  -- rentals (starting on those days)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('name', name, 'n', n, 'nights', days, 'total', total) order by total desc), '[]') into x from (
      select coalesce(it.name, 'Rental') name, count(*) n, sum(greatest(t.ends_on - t.starts_on, 1)) days, coalesce(sum(t.price_thb), 0) total
      from __P__.rentals t left join __P__.rental_items it on it.id = t.item_id
      where t.status <> 'cancelled' and t.hold_until is null and t.starts_on between p_from and p_to group by 1) q;
    r := r || jsonb_build_object('rentals', x);
  exception when others then r := r || jsonb_build_object('rentals', '[]'::jsonb); end;

  return r || jsonb_build_object('from', p_from, 'to', p_to);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200161, 11, 'patch', 'sales_ranking:1200161', $TPL$revoke all on function __P__.sales_ranking(date, date) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200162, 11, 'patch', 'sales_ranking:1200162', $TPL$grant execute on function __P__.sales_ranking(date, date) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006401, 10, 'patch', 'sales_ranking:1006401', $TPL$do $p$
declare s text; f regprocedure;
begin
  -- coaches see the About you form only while the business allows it
  f := to_regprocedure('__P__.customer_intake_get(uuid)');
  if f is not null then
    s := pg_get_functiondef(f);
    if position('coach_about' in s) = 0 then
      if position('if not __Q__.coach_staff() then raise exception ''Only coaches and managers can see this.''; end if;' in s) = 0 then raise notice 'customer_intake_get is a different version, skipped';
      else
        execute replace(s, 'if not __Q__.coach_staff() then raise exception ''Only coaches and managers can see this.''; end if;',
          'if not __Q__.coach_staff() then raise exception ''Only coaches and managers can see this.''; end if;
  if coalesce(__Q__.staff_role(), '''') <> ''manager'' and not __Q__.feature(''coach_about'', true) then raise exception ''The About you form is for managers only here.''; end if;');
        if position('coach_about' in pg_get_functiondef(f)) = 0 then raise exception 'customer_intake_get patch did not apply'; end if;
      end if;
    end if;
  end if;

  -- each private in the coach app carries the customer id, so the coach can open their About you form
  f := to_regprocedure('__P__.coach_home()');
  if f is not null then
    s := pg_get_functiondef(f);
    if position('''cid'', p.customer_id' in s) = 0 then
      if position('''notes'', p.notes,' in s) = 0 then raise notice 'coach_home is a different version, skipped';
      else
        execute replace(s, '''notes'', p.notes,', '''notes'', p.notes, ''cid'', p.customer_id,');
        if position('''cid'', p.customer_id' in pg_get_functiondef(f)) = 0 then raise exception 'coach_home patch did not apply'; end if;
      end if;
    end if;
  end if;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'sales_ranking:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
