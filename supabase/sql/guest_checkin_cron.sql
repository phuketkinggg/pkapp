-- Live database only (where the checkin function runs): weekly card payments (the function checks the weekday set in Settings, Welcome email)
-- and deleting passport photos 30 days after the stay. Both run every morning, Bangkok time.
select cron.unschedule(jobname) from cron.job where jobname in ('card-weekly', 'guest-docs-clean');
select cron.schedule('card-weekly', '15 3 * * *', $$
  select net.http_post(
    url := 'https://jijnshwduhgegacfvpkh.supabase.co/functions/v1/checkin',
    headers := jsonb_build_object('Content-Type','application/json','x-sync-token',(select value from private.sync_settings where key='sync_token')),
    body := '{"mode":"weekly"}'::jsonb,
    timeout_milliseconds := 60000)
$$);
select cron.schedule('guest-docs-clean', '40 20 * * *', $$
  select net.http_post(
    url := 'https://jijnshwduhgegacfvpkh.supabase.co/functions/v1/checkin',
    headers := jsonb_build_object('Content-Type','application/json','x-sync-token',(select value from private.sync_settings where key='sync_token')),
    body := '{"mode":"clean"}'::jsonb,
    timeout_milliseconds := 60000)
$$);
