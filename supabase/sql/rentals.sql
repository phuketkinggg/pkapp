-- Rentals (feature rentals, off unless switched on): motorbikes, cars, bicycles or anything rented by the day.
-- rental_items: the fleet (prices per day, week and month, deposit, plate, GPS tracker link, insurance and tax dates, service every so many km or days)
-- rentals: who has what, from when to when, the price, deposit, km out and back, passport and licence seen, the signed contract
-- rental_service: the service and repair log of each item
-- The contract text is a setting (app_settings rental_contract), with {name}, {item}, {plate}, {from}, {to}, {price}, {deposit}, {business}.
-- Rent is paid like any payment (payments.rental_id), so it shows in money taken; deposits are held, not income.

create table if not exists public.rental_items (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  kind text not null default 'Motorbike',
  plate text, photo_url text, notes text,
  price_day int not null default 0, price_week int, price_month int, deposit_thb int not null default 0,
  gps_url text, gps_id text,
  km int, service_every_km int, service_every_days int, last_service_on date, last_service_km int,
  insurance_until date, tax_until date,
  active boolean not null default true, sort int not null default 0,
  created_at timestamptz not null default now());

create table if not exists public.rentals (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.rental_items(id),
  customer_id uuid references public.customers(id),
  guest_name text, phone text,
  starts_on date not null, ends_on date not null check (ends_on >= starts_on),
  status text not null default 'booked' check (status in ('booked','out','back','cancelled')),
  price_thb int not null default 0, deposit_thb int not null default 0,
  deposit_state text not null default 'none' check (deposit_state in ('none','held','returned','kept')), deposit_method text, deposit_note text,
  km_out int, km_back int, passport text, licence text, notes text,
  contract_text text, signature text, signed_at timestamptz,
  out_at timestamptz, back_at timestamptz, by_staff uuid,
  created_at timestamptz not null default now());
create index if not exists rentals_item_dates on public.rentals (item_id, starts_on, ends_on) where status <> 'cancelled';

create table if not exists public.rental_service (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.rental_items(id) on delete cascade,
  done_on date not null default current_date, km int, what text not null, cost_thb int, by_staff uuid,
  created_at timestamptz not null default now());

alter table public.payments add column if not exists rental_id uuid;

alter table public.rental_items enable row level security;
alter table public.rentals enable row level security;
alter table public.rental_service enable row level security;

-- who may work with rentals: the front desk, resort staff, admins and managers
create or replace function private.rental_staff() returns boolean language sql stable security definer set search_path = '' as $f$
  select coalesce(private.staff_role() in ('manager','admin','front_desk','resort'), false)
$f$;

drop policy if exists rental_items_rw on public.rental_items;
create policy rental_items_rw on public.rental_items for all to authenticated using (private.rental_staff()) with check (private.rental_staff());
drop policy if exists rentals_rw on public.rentals;
create policy rentals_rw on public.rentals for all to authenticated using (private.rental_staff()) with check (private.rental_staff());
drop policy if exists rental_service_rw on public.rental_service;
create policy rental_service_rw on public.rental_service for all to authenticated using (private.rental_staff()) with check (private.rental_staff());
grant select, insert, update, delete on public.rental_items, public.rentals, public.rental_service to authenticated;

-- the same item cannot be rented twice for the same days
create or replace function private.rental_no_overlap() returns trigger language plpgsql security definer set search_path = '' as $f$
declare who text;
begin
  if new.status = 'cancelled' then return new; end if;
  select coalesce(c.name, r.guest_name, 'someone') into who from public.rentals r left join public.customers c on c.id = r.customer_id
    where r.item_id = new.item_id and r.id <> new.id and r.status not in ('cancelled','back') and r.starts_on <= new.ends_on and r.ends_on >= new.starts_on limit 1;
  if found then raise exception 'That one is already rented to % for some of those days. Choose another or other dates.', who; end if;
  return new;
end $f$;
drop trigger if exists rentals_no_overlap on public.rentals;
create trigger rentals_no_overlap before insert or update of item_id, starts_on, ends_on, status on public.rentals
  for each row execute function private.rental_no_overlap();

-- the price for some days: whole months, then whole weeks, then days, whichever is cheaper
create or replace function public.rental_price(p_item uuid, p_from date, p_to date) returns int language plpgsql stable security definer set search_path = '' as $f$
declare it public.rental_items; n int := greatest(p_to - p_from + 1, 1); best int; r int; d int;
begin
  select * into it from public.rental_items where id = p_item;
  if it.id is null then return 0; end if;
  best := n * it.price_day;
  -- weeks and the days left (the days never cost more than a week)
  if it.price_week is not null then best := least(best, (n / 7) * it.price_week + least((n % 7) * it.price_day, it.price_week)); end if;
  -- months, then the rest priced the cheapest way, never more than a month
  if it.price_month is not null then
    d := n % 30; r := d * it.price_day;
    if it.price_week is not null then r := least(r, (d / 7) * it.price_week + least((d % 7) * it.price_day, it.price_week)); end if;
    best := least(best, (n / 30) * it.price_month + least(r, it.price_month));
  end if;
  return best;
end $f$;

-- hand over: km, documents, deposit, contract signed; rent paid now (optional)
create or replace function public.rental_out(p_id uuid, p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare r public.rentals; it public.rental_items; txt text; tpl text; biz text; v uuid; paid int := coalesce((p->>'pay_thb')::int, 0);
begin
  if not private.rental_staff() then raise exception 'Not allowed.'; end if;
  if not private.feature('rentals', false) then raise exception 'Switched off in Settings, Features.'; end if;
  select * into r from public.rentals where id = p_id for update;
  if r.id is null or r.status <> 'booked' then raise exception 'That rental is not waiting to go out.'; end if;
  select * into it from public.rental_items where id = r.item_id;
  if coalesce(p->>'signature', '') !~ '^data:image/png;base64,' then raise exception 'The customer has to sign the contract first.'; end if;
  biz := private.biz_main();
  tpl := coalesce(nullif((select value from public.app_settings where key = 'rental_contract'), ''),
    E'Rental agreement with {business}\n\nRenter: {name}\nVehicle: {item} {plate}\nFrom {from} to {to}\nRent: {price} THB. Deposit: {deposit} THB, returned when the vehicle comes back in the same condition.\n\nThe renter holds a valid driving licence for this vehicle, wears a helmet, follows Thai traffic law and does not lend the vehicle to anyone. The renter pays for fines, damage and loss while the vehicle is with them, up to its value, and for fuel used. The vehicle is returned on the agreed day, or extra days are charged. The vehicle may have a GPS tracker.\n\nSigned by the renter below.');
  txt := replace(replace(replace(replace(replace(replace(replace(replace(tpl,
    '{business}', coalesce(biz, '')), '{name}', coalesce((select name from public.customers where id = r.customer_id), r.guest_name, '')),
    '{item}', it.name), '{plate}', coalesce(it.plate, '')), '{from}', to_char(r.starts_on, 'FMDD Mon YYYY')), '{to}', to_char(r.ends_on, 'FMDD Mon YYYY')),
    '{price}', to_char(r.price_thb, 'FM999,999,990')), '{deposit}', to_char(coalesce((p->>'deposit_thb')::int, r.deposit_thb), 'FM999,999,990'));
  update public.rentals set status = 'out', out_at = now(), km_out = nullif(p->>'km_out', '')::int, passport = nullif(left(p->>'passport', 80), ''), licence = nullif(left(p->>'licence', 80), ''),
    deposit_thb = coalesce((p->>'deposit_thb')::int, deposit_thb), deposit_state = case when coalesce((p->>'deposit_thb')::int, deposit_thb) > 0 then 'held' else 'none' end,
    deposit_method = nullif(p->>'deposit_method', ''), contract_text = txt, signature = left(p->>'signature', 400000), signed_at = now(), by_staff = private.my_staff_id()
  where id = r.id;
  if nullif(p->>'km_out', '') is not null then update public.rental_items set km = greatest(coalesce(km, 0), (p->>'km_out')::int) where id = it.id; end if;
  if paid > 0 then
    v := private.pay_insert(r.customer_id, null, null, null, paid, coalesce(nullif(p->>'method', ''), 'cash'), private.bkk_today(), 'Rental: ' || it.name || coalesce(' ' || it.plate, ''));
    update public.payments set rental_id = r.id where id = v;
  end if;
  return jsonb_build_object('ok', true);
end $f$;

-- coming back: km, deposit returned or kept (with why), any rent still to pay
create or replace function public.rental_back(p_id uuid, p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare r public.rentals; it public.rental_items; v uuid; paid int := coalesce((p->>'pay_thb')::int, 0); kept text := coalesce(p->>'deposit', 'returned');
begin
  if not private.rental_staff() then raise exception 'Not allowed.'; end if;
  select * into r from public.rentals where id = p_id for update;
  if r.id is null or r.status <> 'out' then raise exception 'That rental is not out.'; end if;
  select * into it from public.rental_items where id = r.item_id;
  if kept = 'kept' and coalesce(btrim(p->>'note'), '') = '' then raise exception 'Say why the deposit is kept.'; end if;
  update public.rentals set status = 'back', back_at = now(), km_back = nullif(p->>'km_back', '')::int,
    deposit_state = case when deposit_state = 'held' then (case when kept = 'kept' then 'kept' else 'returned' end) else deposit_state end,
    deposit_note = nullif(left(p->>'note', 300), ''), ends_on = least(ends_on, greatest(starts_on, private.bkk_today()))
  where id = r.id;
  if nullif(p->>'km_back', '') is not null then update public.rental_items set km = greatest(coalesce(km, 0), (p->>'km_back')::int) where id = it.id; end if;
  if paid > 0 then
    v := private.pay_insert(r.customer_id, null, null, null, paid, coalesce(nullif(p->>'method', ''), 'cash'), private.bkk_today(), 'Rental: ' || it.name || coalesce(' ' || it.plate, ''));
    update public.payments set rental_id = r.id where id = v;
  end if;
  -- a kept deposit is income: it goes in the money, with the reason
  if kept = 'kept' and r.deposit_thb > 0 then
    v := private.pay_insert(r.customer_id, null, null, null, r.deposit_thb, coalesce(r.deposit_method, 'cash'), private.bkk_today(), 'Rental deposit kept: ' || it.name || '. ' || (p->>'note'));
    update public.payments set rental_id = r.id where id = v;
  end if;
  return jsonb_build_object('ok', true);
end $f$;

-- rent paid on a rental (also part payments)
create or replace function public.rental_pay(p_id uuid, p_amount int, p_method text) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare r public.rentals; it public.rental_items; v uuid;
begin
  if not private.rental_staff() then raise exception 'Not allowed.'; end if;
  select * into r from public.rentals where id = p_id;
  select * into it from public.rental_items where id = r.item_id;
  if r.id is null or coalesce(p_amount, 0) <= 0 then raise exception 'Type the amount paid.'; end if;
  v := private.pay_insert(r.customer_id, null, null, null, p_amount, coalesce(nullif(p_method, ''), 'cash'), private.bkk_today(), 'Rental: ' || it.name || coalesce(' ' || it.plate, ''));
  update public.payments set rental_id = r.id where id = v;
  return jsonb_build_object('ok', true);
end $f$;

-- what has been paid on each rental
create or replace function public.rental_paid() returns jsonb language sql stable security definer set search_path = '' as $f$
  select case when private.rental_staff() then coalesce(jsonb_object_agg(rental_id, s), '{}'::jsonb) else '{}'::jsonb end
  from (select rental_id, sum(amount_thb) s from public.payments where rental_id is not null and not coalesce(voided, false) and note not like 'Rental deposit kept%' group by 1) x;
$f$;

-- a service done: logged, and the item's last service km and date move on
create or replace function public.rental_service_add(p_item uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $f$
begin
  if not private.rental_staff() then raise exception 'Not allowed.'; end if;
  if coalesce(btrim(p->>'what'), '') = '' then raise exception 'Say what was done.'; end if;
  insert into public.rental_service (item_id, done_on, km, what, cost_thb, by_staff)
    values (p_item, coalesce(nullif(p->>'done_on', '')::date, private.bkk_today()), nullif(p->>'km', '')::int, left(p->>'what', 300), nullif(p->>'cost_thb', '')::int, private.my_staff_id());
  if coalesce((p->>'is_service')::boolean, true) then
    update public.rental_items set last_service_on = coalesce(nullif(p->>'done_on', '')::date, private.bkk_today()),
      last_service_km = coalesce(nullif(p->>'km', '')::int, last_service_km), km = greatest(coalesce(km, 0), coalesce(nullif(p->>'km', '')::int, 0)) where id = p_item;
  end if;
end $f$;

revoke all on function public.rental_out(uuid, jsonb), public.rental_back(uuid, jsonb), public.rental_pay(uuid, int, text), public.rental_paid(), public.rental_service_add(uuid, jsonb), public.rental_price(uuid, date, date) from public, anon;
grant execute on function public.rental_out(uuid, jsonb), public.rental_back(uuid, jsonb), public.rental_pay(uuid, int, text), public.rental_paid(), public.rental_service_add(uuid, jsonb), public.rental_price(uuid, date, date) to authenticated;

notify pgrst, 'reload schema';
