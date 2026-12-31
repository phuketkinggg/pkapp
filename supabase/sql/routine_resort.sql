-- Daily jobs: the resort manager (role resort) can see the week and set the jobs, like a manager.
-- Edits the routine functions by text replacement; skips cleanly where they are missing or already changed.
do $m$
declare f text; d text; n text;
begin
  foreach f in array array['public.routine_today()','public.routine_tick(uuid,boolean)','public.routine_week(date)','public.routine_save(jsonb)','public.routine_remove(uuid)'] loop
    if to_regprocedure(f) is null then raise notice '% missing, skipped', f; continue; end if;
    d := pg_get_functiondef(to_regprocedure(f));
    if position('''admin'',''resort''' in d) > 0 then continue; end if;
    n := replace(replace(d, $q$m.role in ('manager','admin')$q$, $q$m.role in ('manager','admin','resort')$q$),
                 $q$m.role not in ('manager','admin')$q$, $q$m.role not in ('manager','admin','resort')$q$);
    if n = d then raise notice '%: older version, skipped', f; else execute n; end if;
  end loop;
end $m$;
notify pgrst, 'reload schema';
