delete from mf.template where name like 'welcome_classes:%';
insert into mf.template (ord, phase, kind, name, sql) values (1005401, 10, 'patch', 'welcome_classes:1005401', $TPL$do $p$
declare s text; f regprocedure := to_regprocedure('__Q__.pkg_welcome_text(uuid)'); a text; b text;
begin
  if f is null then raise notice 'pkg_welcome_text not here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('/* welcome_classes */' in s) > 0 then raise notice 'already done'; return; end if;
  a := $a$  select string_agg(t || ' ' || n, E'\n' order by t) into cls from (
    select to_char(c.start_time, 'HH24:MI') t, min(split_part(c.title, ',', 1)) n from __P__.classes c
    where not coalesce(c.no_checkin, false) and c.day between 1 and 5 group by 1) x;$a$;
  b := $b$  /* welcome_classes */
  select string_agg(t || ' ' || n || case when nd < 5 then ' (' || dl || ')' else '' end, E'\n' order by t) into cls from (
    select to_char(c.start_time, 'HH24:MI') t, min(split_part(c.title, ',', 1)) n, count(distinct c.day) nd,
      (select string_agg((array['Mon','Tue','Wed','Thu','Fri'])[d], ', ' order by d) from unnest(array_agg(distinct c.day)) d) dl
    from __P__.classes c, (select coalesce(k.covers, '{}') cv, coalesce(k.name, '') kn from __P__.packages k where k.id = o.package_id) pk
    where not coalesce(c.no_checkin, false) and c.day between 1 and 5 and not coalesce(c.grading, false)
      and (c.title !~* '\mkids?\M' or 'Kids' = any (pk.cv) or pk.kn ~* '\mkids?\M')
      and (c.title !~* 'women' or pk.kn ~* 'women')
      and (cardinality(pk.cv) = 0 or c.discipline is null or c.discipline = any (pk.cv) or (c.discipline = 'Muay Thai' and 'Kids' = any (pk.cv)))
    group by 1) x;$b$;
  if position(a in s) = 0 then raise notice 'pkg_welcome_text is a different version, skipped'; return; end if;
  execute replace(s, a, b);
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'welcome_classes:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
