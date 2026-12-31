insert into mf.template (ord, phase, kind, name, sql) values (312002, 3, 'patch', 'staff_work_week:312002', $TPL$alter table __P__.staff add column if not exists work_week jsonb;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1011002, 10, 'patch', 'staff_work_week:1011002', $TPL$do $g$ begin
  if exists (select 1 from information_schema.column_privileges where table_schema = '__P__' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'SELECT') then
    grant select (work_week) on __P__.staff to authenticated;
  end if;
  if exists (select 1 from information_schema.column_privileges where table_schema = '__P__' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'UPDATE') then
    grant update (work_week) on __P__.staff to authenticated;
  end if;
end $g$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (412002, 4, 'patch', 'staff_work_week:412002', $TPL$create or replace function __Q__.staff_start(s __P__.staff, d date) returns time language sql stable set search_path to '' as $f$
  select case when s.work_week is not null and s.work_week <> '{}'::jsonb
    then nullif(s.work_week -> ((extract(isodow from d)::int - 1)::text) ->> 'start', '')::time
    else case when s.work_start is not null and (extract(isodow from d)::int - 1) = any (coalesce(nullif(s.work_days, '{}'), array[0,1,2,3,4,5,6])) then s.work_start end end
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (412003, 4, 'patch', 'staff_work_week:412003', $TPL$create or replace function __Q__.staff_end(s __P__.staff, d date) returns time language sql stable set search_path to '' as $f$
  select case when __Q__.staff_start(s, d) is null then null
    when s.work_week is not null and s.work_week <> '{}'::jsonb then nullif(s.work_week -> ((extract(isodow from d)::int - 1)::text) ->> 'end', '')::time
    else s.work_end end
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1011003, 10, 'patch', 'staff_work_week:1011003', $TPL$do $m$
declare d text; n text;
begin
  if to_regprocedure('__P__.staff_hours(date,date)') is null then raise notice 'staff_hours missing, skipped'; return; end if;
  d := pg_get_functiondef('__P__.staff_hours(date,date)'::regprocedure);
  if position('staff_start' in d) > 0 then return; end if;
  n := regexp_replace(d, $r$when\s+'shift'\s+then\s+s\.work_start$r$, $s$when 'shift' then __Q__.staff_start(s, c.day)$s$);
  n := regexp_replace(n, $r$'time',\s*to_char\(s\.work_start,\s*'HH24:MI'\),\s*'what',\s*'Shift '\s*\|\|\s*to_char\(s\.work_start,\s*'HH24:MI'\)\s*\|\|\s*coalesce\(' to '\s*\|\|\s*to_char\(s\.work_end,\s*'HH24:MI'\),\s*''\)$r$,
    $s$'time', to_char(__Q__.staff_start(s, d::date),'HH24:MI'), 'what', 'Shift ' || to_char(__Q__.staff_start(s, d::date),'HH24:MI') || coalesce(' to ' || to_char(__Q__.staff_end(s, d::date),'HH24:MI'),'')$s$);
  n := regexp_replace(n, $r$order\s+by\s+d\s+desc,\s*s\.work_start\)$r$, $s$order by d desc, __Q__.staff_start(s, d::date))$s$);
  n := regexp_replace(n, $r$join\s+public\.staff\s+s\s+on\s+s\.active\s+and\s+s\.work_start\s+is\s+not\s+null\s+and\s+\(extract\(isodow\s+from\s+d\)::int\s*-\s*1\)\s*=\s*any\s*\(coalesce\(s\.work_days,\s*array\[0,1,2,3,4,5,6\]\)\)$r$,
    $s$join __P__.staff s on s.active and __Q__.staff_start(s, d::date) is not null$s$);
  n := regexp_replace(n, $r$or\s+s\.work_start\s*<\s*\(now\(\)\s+at\s+time\s+zone\s+private\.tz\(\)\)::time\)$r$, $s$or __Q__.staff_start(s, d::date) < (now() at time zone __Q__.tz())::time)$s$);
  if position('work_start' in n) > 0 or position('staff_start' in n) = 0 then raise notice 'staff_hours: older version, skipped'; return; end if;
  execute n;
end $m$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1011004, 10, 'patch', 'staff_work_week:1011004', $TPL$do $m$
declare d text; n text;
begin
  if to_regprocedure('__P__.staff_my_work(date,date)') is null then raise notice 'staff_my_work missing, skipped'; return; end if;
  d := pg_get_functiondef('__P__.staff_my_work(date,date)'::regprocedure);
  if position('work_week' in d) > 0 then return; end if;
  n := regexp_replace(d, $r$'work_days',\s*to_jsonb\(s\.work_days\),$r$, $s$'work_days', to_jsonb(s.work_days), 'work_week', s.work_week,$s$);
  if n = d then raise notice 'staff_my_work: older version, skipped'; else execute n; end if;
end $m$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'staff_work_week:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
