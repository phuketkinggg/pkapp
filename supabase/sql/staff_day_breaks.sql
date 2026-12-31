-- Lunch break for each day: with Different hours each day, each day in staff.work_week can carry its own lunch break
-- ({"0":{"start":"08:00","end":"17:00","bs":"12:00","be":"13:00"}}). A day without "bs" uses the usual break_start and break_end.
-- Online spa bookings now go by each day's own hours and lunch break. Needs staff_work_week.sql (private.staff_start, private.staff_end).
create or replace function private.staff_bstart(s public.staff, d date) returns time language sql stable set search_path to '' as $f$
  select case when s.work_week is not null and s.work_week <> '{}'::jsonb
      and (s.work_week -> ((extract(isodow from d)::int - 1)::text)) ? 'bs'
    then nullif(s.work_week -> ((extract(isodow from d)::int - 1)::text) ->> 'bs', '')::time
    else s.break_start end
$f$;
create or replace function private.staff_bend(s public.staff, d date) returns time language sql stable set search_path to '' as $f$
  select case when s.work_week is not null and s.work_week <> '{}'::jsonb
      and (s.work_week -> ((extract(isodow from d)::int - 1)::text)) ? 'bs'
    then nullif(s.work_week -> ((extract(isodow from d)::int - 1)::text) ->> 'be', '')::time
    else s.break_end end
$f$;
do $m$
declare r regprocedure; f text; g text;
begin
  r := to_regprocedure('private.spa_free_staff(uuid,date,time without time zone,uuid,uuid)');
  if r is null then raise notice 'spa_free_staff missing, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('staff_bstart' in f) > 0 then return; end if;
  g := regexp_replace(f,
    $r$and\s+\(st\.work_days\s+is\s+null\s+or\s+cardinality\(st\.work_days\)\s*=\s*0\s+or\s+\(dow\s*-\s*1\)\s*=\s*any\(st\.work_days\)\)\s+and\s+\(st\.work_start\s+is\s+null\s+or\s+\(t\s*>=\s*st\.work_start\s+and\s+t\s*\+\s*make_interval\(mins\s*=>\s*sv\.minutes\)\s*<=\s*st\.work_end\)\)(\s+and\s+\(st\.break_start\s+is\s+null\s+or\s+st\.break_end\s+is\s+null\s+or\s+t\s*\+\s*make_interval\(mins\s*=>\s*sv\.minutes\)\s*<=\s*st\.break_start\s+or\s+t\s*>=\s*st\.break_end\))?$r$,
    $s$and (case when private.staff_start(st, d) is null
             then st.work_start is null and (st.work_week is null or st.work_week = '{}'::jsonb)
               and (st.work_days is null or cardinality(st.work_days) = 0 or (dow - 1) = any(st.work_days))
             else t >= private.staff_start(st, d) and (private.staff_end(st, d) is null or t + make_interval(mins => sv.minutes) <= private.staff_end(st, d)) end)
      and (private.staff_bstart(st, d) is null or private.staff_bend(st, d) is null or t + make_interval(mins => sv.minutes) <= private.staff_bstart(st, d) or t >= private.staff_bend(st, d))$s$);
  if g = f then raise notice 'spa_free_staff: older version, skipped'; return; end if;
  execute g;
  if position('staff_bstart' in pg_get_functiondef(r)) = 0 then raise exception 'spa_free_staff patch did not apply'; end if;
end $m$;
