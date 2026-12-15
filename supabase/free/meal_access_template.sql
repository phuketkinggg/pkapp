insert into mf.template (ord, phase, kind, name, sql) values (408601, 4, 'patch', 'meal_access:408601', $TPL$create or replace function __Q__.mp_staff() returns boolean language sql stable security definer set search_path = '' as $f$
  select (select auth.uid()) is not null and __Q__.can('meals')
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408602, 4, 'patch', 'meal_access:408602', $TPL$create or replace function __Q__.mp_desk() returns boolean language sql stable security definer set search_path = '' as $f$
  select coalesce(__Q__.staff_role() in ('manager','admin','front_desk','resort','kitchen'), false)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1007301, 10, 'patch', 'meal_access:1007301', $TPL$do $$ begin
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'mp_orders' and policyname = 'mp_orders_desk') then
    create policy mp_orders_desk on __P__.mp_orders for all to authenticated using (__Q__.mp_desk()) with check (__Q__.mp_desk()); end if;
end $$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'meal_access:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
