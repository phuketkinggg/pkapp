-- Live database only (where the auto-msg function runs): automatic messages by group, every 15 minutes.
-- The function does nothing unless the feature auto_msgs is on and a group is switched on.
select cron.unschedule(jobname) from cron.job where jobname = 'auto-msg';
select cron.schedule('auto-msg', '*/15 * * * *', $$
  select net.http_post(
    url := 'https://jijnshwduhgegacfvpkh.supabase.co/functions/v1/auto-msg',
    headers := jsonb_build_object('Content-Type','application/json','x-sync-token',(select value from private.sync_settings where key='sync_token')),
    body := '{"mode":"run"}'::jsonb,
    timeout_milliseconds := 120000)
$$);
