-- Meal plans (feature meal_delivery): who can change the menu.
-- Only the owner (manager) and admins given "Meal plans menu: items, costs and prices" (staff access perm 'meals') can see
-- costs and add or change components, set meals, programs, packages and the website text. The front desk, resort and kitchen
-- still see and confirm the orders. Customers only ever see mp_catalog, which has no costs.

create or replace function private.mp_staff() returns boolean language sql stable security definer set search_path = '' as $f$
  select (select auth.uid()) is not null and private.can('meals')
$f$;

create or replace function private.mp_desk() returns boolean language sql stable security definer set search_path = '' as $f$
  select coalesce(private.staff_role() in ('manager','admin','front_desk','resort','kitchen'), false)
$f$;

do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'mp_orders' and policyname = 'mp_orders_desk') then
    create policy mp_orders_desk on public.mp_orders for all to authenticated using (private.mp_desk()) with check (private.mp_desk()); end if;
end $$;
