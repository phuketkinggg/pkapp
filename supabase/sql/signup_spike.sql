-- Early warning for bot sign-ups: every 15 minutes, 20 or more new logins in an hour leaves a notice for the managers
-- (once every 6 hours at most). Live database: jijnshwduhgegacfvpkh.
create or replace function private.signup_spike_check() returns void language plpgsql security definer set search_path to '' as $f$
declare n int;
begin
  select count(*) into n from auth.users where created_at > now() - interval '1 hour';
  if n >= 20 and not exists (select 1 from public.notices where kind = 'signup' and title like 'Unusual number of sign-ups%' and created_at > now() - interval '6 hours') then
    insert into public.notices (kind, title, detail) values ('signup', 'Unusual number of sign-ups: ' || n || ' in the last hour',
      'This can be bots. Check Customers for made-up names or emails. If it keeps happening, ask for CAPTCHA to be switched on.');
  end if;
end $f$;
select cron.unschedule('signup-spike') where exists (select 1 from cron.job where jobname = 'signup-spike');
select cron.schedule('signup-spike', '*/15 * * * *', 'select private.signup_spike_check()');
