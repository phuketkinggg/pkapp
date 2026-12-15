insert into mf.template (ord, phase, kind, name, sql) values (409101, 4, 'patch', 'meal_kitchen:409101', $TPL$create or replace function __P__.mp_kitchen_day(p_day date default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $f$
declare d date := coalesce(p_day, __Q__.bkk_today()); orders jsonb; prep jsonb;
begin
  if not __Q__.mp_desk() then raise exception 'Only the team can see this.'; end if;
  if not __Q__.feature('meal_delivery', false) then return jsonb_build_object('day', d, 'orders', '[]'::jsonb, 'prep', '[]'::jsonb); end if;

  with o as (
    select o.*, (d - o.start_on) as i,
      greatest(1, (select count(distinct x->>'day') from jsonb_array_elements(o.meals) x)) as n
    from __P__.mp_orders o
    where o.status in ('confirmed', 'paid') and o.start_on is not null and d >= o.start_on and d < o.start_on + greatest(o.days, 1)
  ), m as (
    select o.id, x.meal, coalesce((x.meal->>'slot')::int, 1) slot
    from o, lateral jsonb_array_elements(o.meals) x(meal)
    where coalesce((x.meal->>'day')::int, 1) = (o.i % o.n) + 1
  ), parts as (
    select m.id, m.slot, c.name, c.category, coalesce((p->>'x')::numeric, 1) x, c.kcal, c.protein_g
    from m, lateral jsonb_array_elements(m.meal->'parts') p join __P__.mp_components c on c.id::text = p->>'c'
  ), adds as (
    select o.id, c.name, c.category, least(greatest(coalesce((a->>'qty')::int, 1), 1), 5) qty
    from o, lateral jsonb_array_elements(o.addons) a join __P__.mp_components c on c.id::text = a->>'c'
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', o.id, 'number', o.number, 'name', o.name, 'phone', o.phone, 'zone', o.zone, 'address', o.address, 'window', o.window_text,
      'program', (select pr.name from __P__.mp_programs pr where pr.key = o.program), 'status', o.status,
      'day_no', o.i + 1, 'days', o.days, 'first', o.i = 0, 'last', o.i + 1 = o.days, 'note', o.note,
      'allergies', o.intake->'allergies',
      'meals', (select coalesce(jsonb_agg(jsonb_build_object('slot', m.slot, 'name', m.meal->>'name',
          'parts', (select jsonb_agg(jsonb_build_object('name', pa.name, 'x', pa.x)) from parts pa where pa.id = m.id and pa.slot = m.slot),
          'kcal', (select round(sum(pa.kcal * pa.x)) from parts pa where pa.id = m.id and pa.slot = m.slot),
          'protein', (select round(sum(pa.protein_g * pa.x)) from parts pa where pa.id = m.id and pa.slot = m.slot)) order by m.slot), '[]'::jsonb)
        from m where m.id = o.id),
      'addons', (select coalesce(jsonb_agg(jsonb_build_object('name', ad.name, 'qty', ad.qty)), '[]'::jsonb) from adds ad where ad.id = o.id)
    ) order by o.window_text nulls last, o.zone, o.number), '[]'::jsonb),
    (select coalesce(jsonb_agg(jsonb_build_object('name', t.name, 'category', t.category, 'portions', t.portions)
        order by array_position(array['protein','carb','veg','dressing','snack'], t.category), t.name), '[]'::jsonb)
     from (select name, category, sum(x) portions from (select name, category, x from parts union all select name, category, qty from adds) u group by name, category) t)
  into orders, prep
  from o;

  return jsonb_build_object('day', d, 'orders', orders, 'prep', prep);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201101, 11, 'patch', 'meal_kitchen:1201101', $TPL$revoke all on function __P__.mp_kitchen_day(date) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201102, 11, 'patch', 'meal_kitchen:1201102', $TPL$grant execute on function __P__.mp_kitchen_day(date) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'meal_kitchen:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
