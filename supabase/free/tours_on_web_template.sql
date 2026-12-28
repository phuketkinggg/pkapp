insert into mf.template (ord, phase, kind, name, sql) values (1010801, 10, 'patch', 'tours_on_web:1010801', $TPL$do $$
declare src text;
begin
  if to_regclass('__P__.ticket_events') is null then raise notice 'no tickets here, skipped'; return; end if;
  alter table __P__.ticket_events add column if not exists on_web boolean not null default false;
  select pg_get_functiondef('__P__.ticket_web_list'::regproc) into src;
  if src is null then raise notice 'ticket_web_list missing, skipped'; return; end if;
  if position('e.on_web' in src) > 0 then raise notice 'already applied'; return; end if;
  if position('where e.active and' in src) = 0 then raise notice 'older ticket_web_list, skipped'; return; end if;
  execute replace(src, 'where e.active and', 'where e.active and e.on_web and');
  if position('e.on_web' in pg_get_functiondef('__P__.ticket_web_list'::regproc)) = 0 then raise exception 'tours_on_web patch did not apply'; end if;
end $$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'tours_on_web:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
