delete from mf.template where name like 'staff_day_breaks:%';
insert into mf.template (ord, phase, kind, name, sql) values (412004, 4, 'patch', 'staff_day_breaks:412004', $TPL$create or replace function __Q__.staff_bstart(s __P__.staff, d date) returns time language sql stable set search_path to '' as $f$
  select case when s.work_week is not null and s.work_week <> '{}'::jsonb
      and (s.work_week -> ((extract(isodow from d)::int - 1)::text)) ? 'bs'
    then nullif(s.work_week -> ((extract(isodow from d)::int - 1)::text) ->> 'bs', '')::time
    else s.break_start end
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (412005, 4, 'patch', 'staff_day_breaks:412005', $TPL$create or replace function __Q__.staff_bend(s __P__.staff, d date) returns time language sql stable set search_path to '' as $f$
  select case when s.work_week is not null and s.work_week <> '{}'::jsonb
      and (s.work_week -> ((extract(isodow from d)::int - 1)::text)) ? 'bs'
    then nullif(s.work_week -> ((extract(isodow from d)::int - 1)::text) ->> 'be', '')::time
    else s.break_end end
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1011005, 10, 'patch', 'staff_day_breaks:1011005', $TPL$do $m$
declare r regprocedure; f text; g text;
begin
  r := to_regprocedure('__Q__.spa_free_staff(uuid,date,time without time zone,uuid,uuid)');
  if r is null then raise notice 'spa_free_staff missing, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('staff_bstart' in f) > 0 then return; end if;
  g := regexp_replace(f,
    $r$and\s+\(st\.work_days\s+is\s+null\s+or\s+cardinality\(st\.work_days\)\s*=\s*0\s+or\s+\(dow\s*-\s*1\)\s*=\s*any\(st\.work_days\)\)\s+and\s+\(st\.work_start\s+is\s+null\s+or\s+\(t\s*>=\s*st\.work_start\s+and\s+t\s*\+\s*make_interval\(mins\s*=>\s*sv\.minutes\)\s*<=\s*st\.work_end\)\)(\s+and\s+\(st\.break_start\s+is\s+null\s+or\s+st\.break_end\s+is\s+null\s+or\s+t\s*\+\s*make_interval\(mins\s*=>\s*sv\.minutes\)\s*<=\s*st\.break_start\s+or\s+t\s*>=\s*st\.break_end\))?$r$,
    $s$and (case when __Q__.staff_start(st, d) is null
             then st.work_start is null and (st.work_week is null or st.work_week = '{}'::jsonb)
               and (st.work_days is null or cardinality(st.work_days) = 0 or (dow - 1) = any(st.work_days))
             else t >= __Q__.staff_start(st, d) and (__Q__.staff_end(st, d) is null or t + make_interval(mins => sv.minutes) <= __Q__.staff_end(st, d)) end)
      and (__Q__.staff_bstart(st, d) is null or __Q__.staff_bend(st, d) is null or t + make_interval(mins => sv.minutes) <= __Q__.staff_bstart(st, d) or t >= __Q__.staff_bend(st, d))$s$);
  if g = f then raise notice 'spa_free_staff: older version, skipped'; return; end if;
  execute g;
  if position('staff_bstart' in pg_get_functiondef(r)) = 0 then raise exception 'spa_free_staff patch did not apply'; end if;
end $m$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'staff_day_breaks:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
select count(*) gyms, count(*) filter (where to_regprocedure(g.schema_priv||'.spa_free_staff(uuid,date,time without time zone,uuid,uuid)') is not null) has_spa,
 count(*) filter (where position('staff_bstart' in coalesce(pg_get_functiondef(to_regprocedure(g.schema_priv||'.spa_free_staff(uuid,date,time without time zone,uuid,uuid)')),''))>0) patched,
 count(*) filter (where to_regprocedure(g.schema_priv||'.staff_bstart('||g.schema_pub||'.staff,date)') is not null) fn_ok from mf.gyms g where status='ready'
