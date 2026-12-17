-- Lunch breaks: a staff member's daily break (for example 13:00 to 14:00), set in Staff next to their working hours.
-- Online spa bookings never put a treatment over a therapist's break. Empty means no break.
alter table public.staff add column if not exists break_start time;
alter table public.staff add column if not exists break_end time;

-- spa mode: a therapist is not free for a treatment that overlaps their break (patched in place, skipped where there is no spa booking)
do $p$
declare f text; g text; r regprocedure;
begin
  for r in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'private' and p.proname = 'spa_free_staff' loop
    f := pg_get_functiondef(r);
    if position('break_start' in f) > 0 then continue; end if;
    g := replace(f, '<= st.work_end))',
      '<= st.work_end))' || chr(10) || '      and (st.break_start is null or st.break_end is null or t + make_interval(mins => sv.minutes) <= st.break_start or t >= st.break_end)');
    if g = f then raise notice 'spa_free_staff: older version, break check skipped'; continue; end if;
    execute g;
    if position('break_start' in pg_get_functiondef(r)) = 0 then raise exception 'spa_free_staff break patch did not apply'; end if;
  end loop;
end $p$;
-- staff is read column by column: new columns need their own read grant, or the app cannot load staff
grant select (break_start, break_end) on public.staff to authenticated;
