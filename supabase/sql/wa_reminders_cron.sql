-- Live database only (where the wa-remind function runs): WhatsApp reminders before bookings, checked every 5 minutes.
-- The function does nothing unless the feature wa_reminders is on and WhatsApp is connected.
select cron.unschedule(jobname) from cron.job where jobname = 'wa-remind';
select cron.schedule('wa-remind', '*/5 * * * *', $$
  select net.http_post(
    url := 'https://jijnshwduhgegacfvpkh.supabase.co/functions/v1/wa-remind',
    headers := jsonb_build_object('Content-Type','application/json','x-sync-token',(select value from private.sync_settings where key='sync_token')),
    body := '{"mode":"run"}'::jsonb,
    timeout_milliseconds := 60000)
$$);
