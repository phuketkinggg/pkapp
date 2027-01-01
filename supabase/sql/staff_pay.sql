-- Staff pay and lateness (feature staff_pay, off unless a business turns it on).
-- Pay rates live in their own table that only managers (and admins with the Staff right) can read, so staff never see each other's pay.
-- By the day (for example 400 THB for 9 hours, paid pro rata per hour) or by the hour. The lateness rules are app_settings key late_rules.
create table if not exists public.staff_pay (
  staff_id uuid primary key references public.staff(id) on delete cascade,
  kind text not null default 'day' check (kind in ('day', 'hour')),
  day_thb numeric,
  day_hours numeric default 9,
  hour_thb numeric,
  updated_at timestamptz not null default now()
);
alter table public.staff_pay enable row level security;
revoke all on public.staff_pay from anon;
grant select, insert, update, delete on public.staff_pay to authenticated;
create or replace function private.can_see_pay() returns boolean language sql stable security definer set search_path to '' as $f$
  select exists (select 1 from public.staff s where s.user_id = auth.uid() and s.active
    and (s.role = 'manager' or (s.role = 'admin' and coalesce(s.access -> 'perms', '[]'::jsonb) ? 'staff')))
$f$;
drop policy if exists staff_pay_rw on public.staff_pay;
create policy staff_pay_rw on public.staff_pay for all to authenticated using ((select private.can_see_pay())) with check ((select private.can_see_pay()));
notify pgrst, 'reload schema';
