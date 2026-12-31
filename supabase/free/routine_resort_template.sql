insert into mf.template (ord, phase, kind, name, sql) values (1010996, 10, 'patch', 'routine_resort:1010996', $TPL$do $m$
declare f text; d text; n text;
begin
  foreach f in array array['__P__.routine_today()','__P__.routine_tick(uuid,boolean)','__P__.routine_week(date)','__P__.routine_save(jsonb)','__P__.routine_remove(uuid)'] loop
    if to_regprocedure(f) is null then raise notice '% missing, skipped', f; continue; end if;
    d := pg_get_functiondef(to_regprocedure(f));
    if position('''admin'',''resort''' in d) > 0 then continue; end if;
    n := replace(replace(d, $q$m.role in ('manager','admin')$q$, $q$m.role in ('manager','admin','resort')$q$),
                 $q$m.role not in ('manager','admin')$q$, $q$m.role not in ('manager','admin','resort')$q$);
    if n = d then raise notice '%: older version, skipped', f; else execute n; end if;
  end loop;
end $m$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'routine_resort:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
