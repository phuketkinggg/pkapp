delete from mf.template where name like 'lunch_float_length:%';
insert into mf.template (ord, phase, kind, name, sql) values (312003, 3, 'patch', 'lunch_float_length:312003', $TPL$alter table __P__.staff add column if not exists lunch_min int;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1011006, 10, 'patch', 'lunch_float_length:1011006', $TPL$do $g$ begin
  if exists (select 1 from information_schema.column_privileges where table_schema = '__P__' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'SELECT') then
    grant select (lunch_min) on __P__.staff to authenticated;
  end if;
  if exists (select 1 from information_schema.column_privileges where table_schema = '__P__' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'UPDATE') then
    grant update (lunch_min) on __P__.staff to authenticated;
  end if;
end $g$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (412006, 4, 'patch', 'lunch_float_length:412006', $TPL$create or replace function __Q__.lunch_min(p_staff uuid) returns int language sql stable set search_path to '' as $f$
  select coalesce((select case when lunch_min between 10 and 480 then lunch_min end from __P__.staff where id = p_staff), 60)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1011007, 10, 'patch', 'lunch_float_length:1011007', $TPL$do $m$
declare r regprocedure; f text; g text;
begin
  r := to_regprocedure('__P__.staff_lunch_today()');
  if r is null then raise notice 'staff_lunch_today missing, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('lunch_min' in f) > 0 then return; end if;
  g := replace(f, $s$'back_by', l.started_at + interval '1 hour',$s$, $s$'back_by', l.started_at + make_interval(mins => __Q__.lunch_min(me)), 'minutes', __Q__.lunch_min(me),$s$);
  if position('lunch_min' in g) = 0 then raise notice 'staff_lunch_today: older version, skipped'; return; end if;
  execute g;
end $m$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1011008, 10, 'patch', 'lunch_float_length:1011008', $TPL$do $m$
declare r regprocedure; f text; g text;
begin
  r := to_regprocedure('__P__.staff_lunch(text,text,text)');
  if r is null then raise notice 'staff_lunch missing, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('lunch_min' in f) > 0 then return; end if;
  g := replace(f, $s$'back_by', l.started_at + interval '1 hour'$s$, $s$'back_by', l.started_at + make_interval(mins => __Q__.lunch_min(me))$s$);
  g := replace(g, $s$/ 60)::int - 60);$s$, $s$/ 60)::int - __Q__.lunch_min(me));$s$);
  g := replace(g, $s$' took ' || (60 + v_over) || ' minutes for lunch, ' || v_over || ' more than the 1 hour.'$s$,
    $s$' took ' || (__Q__.lunch_min(me) + v_over) || ' minutes for lunch, ' || v_over || ' more than their ' || __Q__.lunch_min(me) || ' minutes.'$s$);
  if (length(g) - length(replace(g, 'lunch_min', ''))) / 9 < 4 then raise notice 'staff_lunch: older version, skipped'; return; end if;
  execute g;
end $m$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'lunch_float_length:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
select count(*) gyms, count(*) filter (where has_column_privilege('authenticated', g.schema_pub||'.staff', 'lunch_min', 'SELECT')) grant_ok,
 count(*) filter (where to_regprocedure(g.schema_pub||'.staff_lunch(text,text,text)') is not null) has_lunch,
 count(*) filter (where position('lunch_min' in coalesce(pg_get_functiondef(to_regprocedure(g.schema_pub||'.staff_lunch(text,text,text)')),''))>0) lunch_ok,
 count(*) filter (where position('lunch_min' in coalesce(pg_get_functiondef(to_regprocedure(g.schema_pub||'.staff_lunch_today()')),''))>0) today_ok from mf.gyms g where status='ready'
