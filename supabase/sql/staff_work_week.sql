-- Different working hours each day (feature staff_week_hours): staff.work_week = {"0":{"start":"10:00","end":"18:00"}, ...}
-- (0 = Monday). A day not in it is a day off. Empty or null: the old one-time-for-every-day columns (work_start, work_end, work_days) apply.
-- The app keeps work_days, work_start and work_end filled in from the week too (earliest start, latest finish), for older screens.
-- Late and missed shifts (staff_hours) and My work (staff_my_work) use each day's own times.

alter table public.staff add column if not exists work_week jsonb;
do $g$ begin
  if exists (select 1 from information_schema.column_privileges where table_schema = 'public' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'SELECT') then
    grant select (work_week) on public.staff to authenticated;
  end if;
  if exists (select 1 from information_schema.column_privileges where table_schema = 'public' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'UPDATE') then
    grant update (work_week) on public.staff to authenticated;
  end if;
end $g$;

-- that day's start and finish for a staff member, or null when it is a day off for them
create or replace function private.staff_start(s public.staff, d date) returns time language sql stable set search_path to '' as $f$
  select case when s.work_week is not null and s.work_week <> '{}'::jsonb
    then nullif(s.work_week -> ((extract(isodow from d)::int - 1)::text) ->> 'start', '')::time
    else case when s.work_start is not null and (extract(isodow from d)::int - 1) = any (coalesce(nullif(s.work_days, '{}'), array[0,1,2,3,4,5,6])) then s.work_start end end
$f$;
create or replace function private.staff_end(s public.staff, d date) returns time language sql stable set search_path to '' as $f$
  select case when private.staff_start(s, d) is null then null
    when s.work_week is not null and s.work_week <> '{}'::jsonb then nullif(s.work_week -> ((extract(isodow from d)::int - 1)::text) ->> 'end', '')::time
    else s.work_end end
$f$;

-- missed shifts use each day's own start
do $m$
declare d text; n text;
begin
  if to_regprocedure('public.staff_hours(date,date)') is null then raise notice 'staff_hours missing, skipped'; return; end if;
  d := pg_get_functiondef('public.staff_hours(date,date)'::regprocedure);
  if position('staff_start' in d) > 0 then return; end if;
  n := regexp_replace(d, $r$when\s+'shift'\s+then\s+s\.work_start$r$, $s$when 'shift' then private.staff_start(s, c.day)$s$);
  n := regexp_replace(n, $r$'time',\s*to_char\(s\.work_start,\s*'HH24:MI'\),\s*'what',\s*'Shift '\s*\|\|\s*to_char\(s\.work_start,\s*'HH24:MI'\)\s*\|\|\s*coalesce\(' to '\s*\|\|\s*to_char\(s\.work_end,\s*'HH24:MI'\),\s*''\)$r$,
    $s$'time', to_char(private.staff_start(s, d::date),'HH24:MI'), 'what', 'Shift ' || to_char(private.staff_start(s, d::date),'HH24:MI') || coalesce(' to ' || to_char(private.staff_end(s, d::date),'HH24:MI'),'')$s$);
  n := regexp_replace(n, $r$order\s+by\s+d\s+desc,\s*s\.work_start\)$r$, $s$order by d desc, private.staff_start(s, d::date))$s$);
  n := regexp_replace(n, $r$join\s+public\.staff\s+s\s+on\s+s\.active\s+and\s+s\.work_start\s+is\s+not\s+null\s+and\s+\(extract\(isodow\s+from\s+d\)::int\s*-\s*1\)\s*=\s*any\s*\(coalesce\(s\.work_days,\s*array\[0,1,2,3,4,5,6\]\)\)$r$,
    $s$join public.staff s on s.active and private.staff_start(s, d::date) is not null$s$);
  n := regexp_replace(n, $r$or\s+s\.work_start\s*<\s*\(now\(\)\s+at\s+time\s+zone\s+private\.tz\(\)\)::time\)$r$, $s$or private.staff_start(s, d::date) < (now() at time zone private.tz())::time)$s$);
  if position('work_start' in n) > 0 or position('staff_start' in n) = 0 then raise notice 'staff_hours: older version, skipped'; return; end if;
  execute n;
end $m$;

-- My work shows the week
do $m$
declare d text; n text;
begin
  if to_regprocedure('public.staff_my_work(date,date)') is null then raise notice 'staff_my_work missing, skipped'; return; end if;
  d := pg_get_functiondef('public.staff_my_work(date,date)'::regprocedure);
  if position('work_week' in d) > 0 then return; end if;
  n := regexp_replace(d, $r$'work_days',\s*to_jsonb\(s\.work_days\),$r$, $s$'work_days', to_jsonb(s.work_days), 'work_week', s.work_week,$s$);
  if n = d then raise notice 'staff_my_work: older version, skipped'; else execute n; end if;
end $m$;
notify pgrst, 'reload schema';
