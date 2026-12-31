-- Floating lunch length: each team member's floating lunch can be 30 minutes, 1 hour, 1.5 hours, 2 hours and so on (staff.lunch_min, empty = 1 hour).
-- Patches staff_lunch_today and staff_lunch from lunch_float.sql in place; skips cleanly where they are missing or older.
alter table public.staff add column if not exists lunch_min int;
do $g$ begin
  if exists (select 1 from information_schema.column_privileges where table_schema = 'public' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'SELECT') then
    grant select (lunch_min) on public.staff to authenticated;
  end if;
  if exists (select 1 from information_schema.column_privileges where table_schema = 'public' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'UPDATE') then
    grant update (lunch_min) on public.staff to authenticated;
  end if;
end $g$;
create or replace function private.lunch_min(p_staff uuid) returns int language sql stable set search_path to '' as $f$
  select coalesce((select case when lunch_min between 10 and 480 then lunch_min end from public.staff where id = p_staff), 60)
$f$;
do $m$
declare r regprocedure; f text; g text;
begin
  r := to_regprocedure('public.staff_lunch_today()');
  if r is null then raise notice 'staff_lunch_today missing, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('lunch_min' in f) > 0 then return; end if;
  g := replace(f, $s$'back_by', l.started_at + interval '1 hour',$s$, $s$'back_by', l.started_at + make_interval(mins => private.lunch_min(me)), 'minutes', private.lunch_min(me),$s$);
  if position('lunch_min' in g) = 0 then raise notice 'staff_lunch_today: older version, skipped'; return; end if;
  execute g;
end $m$;
do $m$
declare r regprocedure; f text; g text;
begin
  r := to_regprocedure('public.staff_lunch(text,text,text)');
  if r is null then raise notice 'staff_lunch missing, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('lunch_min' in f) > 0 then return; end if;
  g := replace(f, $s$'back_by', l.started_at + interval '1 hour'$s$, $s$'back_by', l.started_at + make_interval(mins => private.lunch_min(me))$s$);
  g := replace(g, $s$/ 60)::int - 60);$s$, $s$/ 60)::int - private.lunch_min(me));$s$);
  g := replace(g, $s$' took ' || (60 + v_over) || ' minutes for lunch, ' || v_over || ' more than the 1 hour.'$s$,
    $s$' took ' || (private.lunch_min(me) + v_over) || ' minutes for lunch, ' || v_over || ' more than their ' || private.lunch_min(me) || ' minutes.'$s$);
  if (length(g) - length(replace(g, 'lunch_min', ''))) / 9 < 4 then raise notice 'staff_lunch: older version, skipped'; return; end if;
  execute g;
end $m$;
notify pgrst, 'reload schema';
