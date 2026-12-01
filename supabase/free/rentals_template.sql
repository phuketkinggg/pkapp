delete from mf.template where name like 'rentals:%';
insert into mf.template (ord, phase, kind, name, sql) values (306701, 3, 'patch', 'rentals:306701', $TPL$create table if not exists __P__.rental_items (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  kind text not null default 'Motorbike',
  plate text, photo_url text, notes text,
  price_day int not null default 0, price_week int, price_month int, deposit_thb int not null default 0,
  gps_url text, gps_id text,
  km int, service_every_km int, service_every_days int, last_service_on date, last_service_km int,
  insurance_until date, tax_until date,
  active boolean not null default true, sort int not null default 0,
  created_at timestamptz not null default now());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (306702, 3, 'patch', 'rentals:306702', $TPL$create table if not exists __P__.rentals (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references __P__.rental_items(id),
  customer_id uuid references __P__.customers(id),
  guest_name text, phone text,
  starts_on date not null, ends_on date not null check (ends_on >= starts_on),
  status text not null default 'booked' check (status in ('booked','out','back','cancelled')),
  price_thb int not null default 0, deposit_thb int not null default 0,
  deposit_state text not null default 'none' check (deposit_state in ('none','held','returned','kept')), deposit_method text, deposit_note text,
  km_out int, km_back int, passport text, licence text, notes text,
  contract_text text, signature text, signed_at timestamptz,
  out_at timestamptz, back_at timestamptz, by_staff uuid,
  created_at timestamptz not null default now());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005601, 10, 'patch', 'rentals:1005601', $TPL$create index if not exists rentals_item_dates on __P__.rentals (item_id, starts_on, ends_on) where status <> 'cancelled';$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (306703, 3, 'patch', 'rentals:306703', $TPL$create table if not exists __P__.rental_service (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references __P__.rental_items(id) on delete cascade,
  done_on date not null default current_date, km int, what text not null, cost_thb int, by_staff uuid,
  created_at timestamptz not null default now());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (306704, 3, 'patch', 'rentals:306704', $TPL$alter table __P__.payments add column if not exists rental_id uuid;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (306705, 3, 'patch', 'rentals:306705', $TPL$alter table __P__.rental_items enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (306706, 3, 'patch', 'rentals:306706', $TPL$alter table __P__.rentals enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (306707, 3, 'patch', 'rentals:306707', $TPL$alter table __P__.rental_service enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406901, 4, 'patch', 'rentals:406901', $TPL$create or replace function __Q__.rental_staff() returns boolean language sql stable security definer set search_path = '' as $f$
  select coalesce(__Q__.staff_role() in ('manager','admin','front_desk','resort'), false)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005602, 10, 'patch', 'rentals:1005602', $TPL$drop policy if exists rental_items_rw on __P__.rental_items;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005603, 10, 'patch', 'rentals:1005603', $TPL$create policy rental_items_rw on __P__.rental_items for all to authenticated using (__Q__.rental_staff()) with check (__Q__.rental_staff());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005604, 10, 'patch', 'rentals:1005604', $TPL$drop policy if exists rentals_rw on __P__.rentals;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005605, 10, 'patch', 'rentals:1005605', $TPL$create policy rentals_rw on __P__.rentals for all to authenticated using (__Q__.rental_staff()) with check (__Q__.rental_staff());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005606, 10, 'patch', 'rentals:1005606', $TPL$drop policy if exists rental_service_rw on __P__.rental_service;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005607, 10, 'patch', 'rentals:1005607', $TPL$create policy rental_service_rw on __P__.rental_service for all to authenticated using (__Q__.rental_staff()) with check (__Q__.rental_staff());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200081, 11, 'patch', 'rentals:1200081', $TPL$grant select, insert, update, delete on __P__.rental_items, __P__.rentals, __P__.rental_service to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406902, 4, 'patch', 'rentals:406902', $TPL$create or replace function __Q__.rental_no_overlap() returns trigger language plpgsql security definer set search_path = '' as $f$
declare who text;
begin
  if new.status = 'cancelled' then return new; end if;
  select coalesce(c.name, r.guest_name, 'someone') into who from __P__.rentals r left join __P__.customers c on c.id = r.customer_id
    where r.item_id = new.item_id and r.id <> new.id and r.status not in ('cancelled','back') and r.starts_on <= new.ends_on and r.ends_on >= new.starts_on limit 1;
  if found then raise exception 'That one is already rented to % for some of those days. Choose another or other dates.', who; end if;
  return new;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (904701, 9, 'patch', 'rentals:904701', $TPL$drop trigger if exists rentals_no_overlap on __P__.rentals;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (904702, 9, 'patch', 'rentals:904702', $TPL$create trigger rentals_no_overlap before insert or update of item_id, starts_on, ends_on, status on __P__.rentals
  for each row execute function __Q__.rental_no_overlap();$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406903, 4, 'patch', 'rentals:406903', $TPL$create or replace function __P__.rental_price(p_item uuid, p_from date, p_to date) returns int language plpgsql stable security definer set search_path = '' as $f$
declare it __P__.rental_items; n int := greatest(p_to - p_from + 1, 1); best int; r int; d int;
begin
  select * into it from __P__.rental_items where id = p_item;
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
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406904, 4, 'patch', 'rentals:406904', $TPL$create or replace function __P__.rental_out(p_id uuid, p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare r __P__.rentals; it __P__.rental_items; txt text; tpl text; biz text; v uuid; paid int := coalesce((p->>'pay_thb')::int, 0);
begin
  if not __Q__.rental_staff() then raise exception 'Not allowed.'; end if;
  if not __Q__.feature('rentals', false) then raise exception 'Switched off in Settings, Features.'; end if;
  select * into r from __P__.rentals where id = p_id for update;
  if r.id is null or r.status <> 'booked' then raise exception 'That rental is not waiting to go out.'; end if;
  select * into it from __P__.rental_items where id = r.item_id;
  if coalesce(p->>'signature', '') !~ '^data:image/png;base64,' then raise exception 'The customer has to sign the contract first.'; end if;
  biz := __Q__.biz_main();
  tpl := coalesce(nullif((select value from __P__.app_settings where key = 'rental_contract'), ''),
    E'Rental agreement with {business}\n\nRenter: {name}\nVehicle: {item} {plate}\nFrom {from} to {to}\nRent: {price} THB. Deposit: {deposit} THB, returned when the vehicle comes back in the same condition.\n\nThe renter holds a valid driving licence for this vehicle, wears a helmet, follows Thai traffic law and does not lend the vehicle to anyone. The renter pays for fines, damage and loss while the vehicle is with them, up to its value, and for fuel used. The vehicle is returned on the agreed day, or extra days are charged. The vehicle may have a GPS tracker.\n\nSigned by the renter below.');
  txt := replace(replace(replace(replace(replace(replace(replace(replace(tpl,
    '{business}', coalesce(biz, '')), '{name}', coalesce((select name from __P__.customers where id = r.customer_id), r.guest_name, '')),
    '{item}', it.name), '{plate}', coalesce(it.plate, '')), '{from}', to_char(r.starts_on, 'FMDD Mon YYYY')), '{to}', to_char(r.ends_on, 'FMDD Mon YYYY')),
    '{price}', to_char(r.price_thb, 'FM999,999,990')), '{deposit}', to_char(coalesce((p->>'deposit_thb')::int, r.deposit_thb), 'FM999,999,990'));
  update __P__.rentals set status = 'out', out_at = now(), km_out = nullif(p->>'km_out', '')::int, passport = nullif(left(p->>'passport', 80), ''), licence = nullif(left(p->>'licence', 80), ''),
    deposit_thb = coalesce((p->>'deposit_thb')::int, deposit_thb), deposit_state = case when coalesce((p->>'deposit_thb')::int, deposit_thb) > 0 then 'held' else 'none' end,
    deposit_method = nullif(p->>'deposit_method', ''), contract_text = txt, signature = left(p->>'signature', 400000), signed_at = now(), by_staff = __Q__.my_staff_id()
  where id = r.id;
  if nullif(p->>'km_out', '') is not null then update __P__.rental_items set km = greatest(coalesce(km, 0), (p->>'km_out')::int) where id = it.id; end if;
  if paid > 0 then
    v := __Q__.pay_insert(r.customer_id, null, null, null, paid, coalesce(nullif(p->>'method', ''), 'cash'), __Q__.bkk_today(), 'Rental: ' || it.name || coalesce(' ' || it.plate, ''));
    update __P__.payments set rental_id = r.id where id = v;
  end if;
  return jsonb_build_object('ok', true);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406905, 4, 'patch', 'rentals:406905', $TPL$create or replace function __P__.rental_back(p_id uuid, p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare r __P__.rentals; it __P__.rental_items; v uuid; paid int := coalesce((p->>'pay_thb')::int, 0); kept text := coalesce(p->>'deposit', 'returned');
begin
  if not __Q__.rental_staff() then raise exception 'Not allowed.'; end if;
  select * into r from __P__.rentals where id = p_id for update;
  if r.id is null or r.status <> 'out' then raise exception 'That rental is not out.'; end if;
  select * into it from __P__.rental_items where id = r.item_id;
  if kept = 'kept' and coalesce(btrim(p->>'note'), '') = '' then raise exception 'Say why the deposit is kept.'; end if;
  update __P__.rentals set status = 'back', back_at = now(), km_back = nullif(p->>'km_back', '')::int,
    deposit_state = case when deposit_state = 'held' then (case when kept = 'kept' then 'kept' else 'returned' end) else deposit_state end,
    deposit_note = nullif(left(p->>'note', 300), ''), ends_on = least(ends_on, greatest(starts_on, __Q__.bkk_today()))
  where id = r.id;
  if nullif(p->>'km_back', '') is not null then update __P__.rental_items set km = greatest(coalesce(km, 0), (p->>'km_back')::int) where id = it.id; end if;
  if paid > 0 then
    v := __Q__.pay_insert(r.customer_id, null, null, null, paid, coalesce(nullif(p->>'method', ''), 'cash'), __Q__.bkk_today(), 'Rental: ' || it.name || coalesce(' ' || it.plate, ''));
    update __P__.payments set rental_id = r.id where id = v;
  end if;
  -- a kept deposit is income: it goes in the money, with the reason
  if kept = 'kept' and r.deposit_thb > 0 then
    v := __Q__.pay_insert(r.customer_id, null, null, null, r.deposit_thb, coalesce(r.deposit_method, 'cash'), __Q__.bkk_today(), 'Rental deposit kept: ' || it.name || '. ' || (p->>'note'));
    update __P__.payments set rental_id = r.id where id = v;
  end if;
  return jsonb_build_object('ok', true);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406906, 4, 'patch', 'rentals:406906', $TPL$create or replace function __P__.rental_pay(p_id uuid, p_amount int, p_method text) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare r __P__.rentals; it __P__.rental_items; v uuid;
begin
  if not __Q__.rental_staff() then raise exception 'Not allowed.'; end if;
  select * into r from __P__.rentals where id = p_id;
  select * into it from __P__.rental_items where id = r.item_id;
  if r.id is null or coalesce(p_amount, 0) <= 0 then raise exception 'Type the amount paid.'; end if;
  v := __Q__.pay_insert(r.customer_id, null, null, null, p_amount, coalesce(nullif(p_method, ''), 'cash'), __Q__.bkk_today(), 'Rental: ' || it.name || coalesce(' ' || it.plate, ''));
  update __P__.payments set rental_id = r.id where id = v;
  return jsonb_build_object('ok', true);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406907, 4, 'patch', 'rentals:406907', $TPL$create or replace function __P__.rental_paid() returns jsonb language sql stable security definer set search_path = '' as $f$
  select case when __Q__.rental_staff() then coalesce(jsonb_object_agg(rental_id, s), '{}'::jsonb) else '{}'::jsonb end
  from (select rental_id, sum(amount_thb) s from __P__.payments where rental_id is not null and not coalesce(voided, false) and note not like 'Rental deposit kept%' group by 1) x;
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406908, 4, 'patch', 'rentals:406908', $TPL$create or replace function __P__.rental_service_add(p_item uuid, p jsonb) returns void language plpgsql security definer set search_path = '' as $f$
begin
  if not __Q__.rental_staff() then raise exception 'Not allowed.'; end if;
  if coalesce(btrim(p->>'what'), '') = '' then raise exception 'Say what was done.'; end if;
  insert into __P__.rental_service (item_id, done_on, km, what, cost_thb, by_staff)
    values (p_item, coalesce(nullif(p->>'done_on', '')::date, __Q__.bkk_today()), nullif(p->>'km', '')::int, left(p->>'what', 300), nullif(p->>'cost_thb', '')::int, __Q__.my_staff_id());
  if coalesce((p->>'is_service')::boolean, true) then
    update __P__.rental_items set last_service_on = coalesce(nullif(p->>'done_on', '')::date, __Q__.bkk_today()),
      last_service_km = coalesce(nullif(p->>'km', '')::int, last_service_km), km = greatest(coalesce(km, 0), coalesce(nullif(p->>'km', '')::int, 0)) where id = p_item;
  end if;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200082, 11, 'patch', 'rentals:1200082', $TPL$revoke all on function __P__.rental_out(uuid, jsonb), __P__.rental_back(uuid, jsonb), __P__.rental_pay(uuid, int, text), __P__.rental_paid(), __P__.rental_service_add(uuid, jsonb), __P__.rental_price(uuid, date, date) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200083, 11, 'patch', 'rentals:1200083', $TPL$grant execute on function __P__.rental_out(uuid, jsonb), __P__.rental_back(uuid, jsonb), __P__.rental_pay(uuid, int, text), __P__.rental_paid(), __P__.rental_service_add(uuid, jsonb), __P__.rental_price(uuid, date, date) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'rentals:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
