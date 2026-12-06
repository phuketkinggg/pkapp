delete from mf.template where name like 'app_order_expiry:%';
insert into mf.template (ord, phase, kind, name, sql) values (407901, 4, 'patch', 'app_order_expiry:407901', $TPL$create or replace function __Q__.app_orders_expire() returns integer
language plpgsql security definer set search_path = '' as $f$
declare d int; n int := 0;
begin
  if not __Q__.feature('app_order_expiry', true) then return 0; end if;
  begin d := coalesce(nullif(btrim((select value from __P__.app_settings where key = 'app_order_days')), '')::int, 7); exception when others then d := 7; end;
  if d is null or d <= 0 then return 0; end if;
  update __P__.purchases p set cancelled = true
    where coalesce(p.ordered_in_app, false) and not coalesce(p.cancelled, false) and not coalesce(p.paid, false) and coalesce(p.paid_thb, 0) = 0
      and p.for_stay is null and p.stay_id is null and p.created_at < now() - make_interval(days => d)
      and not exists (select 1 from __P__.checkins c where c.purchase_id = p.id)
      and not exists (select 1 from __P__.privates x where x.purchase_id = p.id)
      and not exists (select 1 from __P__.payments y where y.purchase_id = p.id and not y.voided);
  get diagnostics n = row_count;
  return n;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200181, 11, 'patch', 'app_order_expiry:1200181', $TPL$revoke all on function __Q__.app_orders_expire() from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006601, 10, 'patch', 'app_order_expiry:1006601', $TPL$do $p$ declare q text := (select n.nspname from pg_proc f join pg_namespace n on n.oid = f.pronamespace where f.oid = '__Q__.app_orders_expire()'::regprocedure);
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'app-orders-expire-' || q;
    perform cron.schedule('app-orders-expire-' || q, '25 3 * * *', format('select %I.app_orders_expire()', q));
  end if;
exception when others then raise notice 'app-orders-expire not scheduled: %', sqlerrm;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'app_order_expiry:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
