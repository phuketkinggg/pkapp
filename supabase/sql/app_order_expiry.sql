-- Orders made in the customer app to pay at the desk cancel themselves when nobody pays or uses them within a number of days
-- (app_settings app_order_days, default 7; feature app_order_expiry, on by default). Nothing paid is ever touched, and nothing
-- that belongs to a room booking (those follow their booking). Runs every night. Safe to run again.

create or replace function private.app_orders_expire() returns integer
language plpgsql security definer set search_path = '' as $f$
declare d int; n int := 0;
begin
  if not private.feature('app_order_expiry', true) then return 0; end if;
  begin d := coalesce(nullif(btrim((select value from public.app_settings where key = 'app_order_days')), '')::int, 7); exception when others then d := 7; end;
  if d is null or d <= 0 then return 0; end if;
  update public.purchases p set cancelled = true
    where coalesce(p.ordered_in_app, false) and not coalesce(p.cancelled, false) and not coalesce(p.paid, false) and coalesce(p.paid_thb, 0) = 0
      and p.for_stay is null and p.stay_id is null and p.created_at < now() - make_interval(days => d)
      and not exists (select 1 from public.checkins c where c.purchase_id = p.id)
      and not exists (select 1 from public.privates x where x.purchase_id = p.id)
      and not exists (select 1 from public.payments y where y.purchase_id = p.id and not y.voided);
  get diagnostics n = row_count;
  return n;
end $f$;
revoke all on function private.app_orders_expire() from public, anon, authenticated;

do $p$ declare q text := (select n.nspname from pg_proc f join pg_namespace n on n.oid = f.pronamespace where f.oid = 'private.app_orders_expire()'::regprocedure);
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'app-orders-expire-' || q;
    perform cron.schedule('app-orders-expire-' || q, '25 3 * * *', format('select %I.app_orders_expire()', q));
  end if;
exception when others then raise notice 'app-orders-expire not scheduled: %', sqlerrm;
end $p$;
