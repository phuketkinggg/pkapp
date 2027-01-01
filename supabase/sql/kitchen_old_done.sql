-- Kitchen tickets nobody marked Ready are cleared from the kitchen screen after a day (every night at 04:10).
-- Only the kitchen screen changes: payment status (paid or waiting) is not touched.
update public.shop_orders set kitchen_status = 'done' where kitchen_status in ('new','preparing') and created_at < now() - interval '1 day';
select cron.unschedule('kitchen-old-done') where exists (select 1 from cron.job where jobname = 'kitchen-old-done');
select cron.schedule('kitchen-old-done', '10 4 * * *', $$update public.shop_orders set kitchen_status = 'done' where kitchen_status in ('new','preparing') and created_at < now() - interval '1 day'$$);
