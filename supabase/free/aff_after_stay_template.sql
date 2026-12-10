delete from mf.template where name like 'aff_after_stay:%';
insert into mf.template (ord, phase, kind, name, sql) values (1006701, 10, 'patch', 'aff_after_stay:1006701', $TPL$do $p$
begin
  if to_regprocedure('__Q__.aff_state(__P__.stays)') is null then raise notice 'aff_state not here, skipped'; return; end if;
  if to_regprocedure('__Q__.feature(text,boolean)') is null then raise notice '__Q__.feature not here, skipped'; return; end if;
  execute $f$
create or replace function __Q__.aff_state(s __P__.stays) returns text language sql stable set search_path to '' as $q$
  select case
    when s.status = 'cancelled' then 'cancelled'
    when __Q__.feature('aff_after_stay', false) then
      case when s.status = 'out' or (s.status = 'in' and s.check_out < __Q__.bkk_today()) then 'earned' else 'coming' end
    when s.status = 'booked' and s.check_in > __Q__.bkk_today() then 'coming'
    else 'earned' end
$q$;
$f$;
  if position('aff_after_stay' in pg_get_functiondef('__Q__.aff_state(__P__.stays)'::regprocedure)) = 0 then raise exception 'aff_state patch did not apply'; end if;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'aff_after_stay:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
