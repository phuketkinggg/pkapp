insert into mf.template (ord, phase, kind, name, sql) values (1010951, 10, 'patch', 'brief_no_cancelled:1010951', $TPL$do $$
declare src text;
begin
  if to_regprocedure('__P__.coach_brief(date)') is null then raise notice 'no coach_brief here, skipped'; return; end if;
  src := pg_get_functiondef('__P__.coach_brief(date)'::regprocedure);
  if position('s3.status = ''cancelled''' in src) > 0 then raise notice 'already applied'; return; end if;
  if position('(s.id is not null or p.arrival = p_day)' in src) = 0 then raise notice 'older coach_brief, skipped'; return; end if;
  execute replace(src, '(s.id is not null or p.arrival = p_day)',
    '(s.id is not null or (p.arrival = p_day and not exists (select 1 from __P__.stays s3 where s3.customer_id = c.id and s3.check_in = p_day and s3.status = ''cancelled'')))');
  if position('s3.status = ''cancelled''' in pg_get_functiondef('__P__.coach_brief(date)'::regprocedure)) = 0 then raise exception 'brief_no_cancelled did not apply'; end if;
end $$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'brief_no_cancelled:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
