-- Gift vouchers (feature gift_vouchers, on by default).
-- Any package bought on the website can be a gift: the buyer ticks "This is a gift", types who it is for (and their email if they want
-- it sent to them too). Once paid, a voucher is made with the next number (Settings: prefix and next number, for example PK079),
-- valid for a set number of months (6 unless changed), and emailed to the buyer and the person it is for.
-- The package waits under "Gift vouchers, not used yet" until the front desk redeems the voucher (Shop, Gift vouchers, Redeem):
-- then it moves to the person, with its payment, and starts. An expired voucher cannot be redeemed.

create table if not exists public.vouchers (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  token uuid not null default gen_random_uuid(),
  order_id uuid,
  purchase_id uuid,
  package_id uuid,
  package_name text,
  price_thb integer,
  buyer_name text,
  buyer_email text,
  to_name text,
  to_email text,
  message text,
  valid_until date not null,
  status text not null default 'active' check (status in ('active','redeemed','void')),
  redeemed_at timestamptz,
  redeemed_customer uuid,
  redeemed_by uuid,
  mailed_at timestamptz,
  mail_error text,
  source text not null default 'web',
  created_at timestamptz not null default now()
);
alter table public.vouchers enable row level security;
revoke all on public.vouchers from anon, authenticated;
alter table public.web_pkg_orders add column if not exists gift jsonb;

-- settings: prefix, next number, months valid (app_settings gift_vouchers)
create or replace function private.voucher_cfg() returns jsonb language sql stable security definer set search_path = '' as $f$
  select jsonb_build_object('prefix', 'GV', 'next', 1, 'months', 6)
    || coalesce((select case when value ~ '^\s*\{' then value::jsonb end from public.app_settings where key = 'gift_vouchers'), '{}'::jsonb)
$f$;
revoke all on function private.voucher_cfg() from public, anon, authenticated;

create or replace function private.voucher_next_code() returns text language plpgsql security definer set search_path = '' as $f$
declare c jsonb := private.voucher_cfg(); n int := greatest(coalesce((c->>'next')::int, 1), 1); vcode text;
begin
  perform 1 from public.app_settings where key = 'gift_vouchers' for update;
  loop
    vcode := upper(coalesce(nullif(btrim(c->>'prefix'), ''), 'GV')) || lpad(n::text, 3, '0');
    exit when not exists (select 1 from public.vouchers x where x.code = vcode);
    n := n + 1;
  end loop;
  insert into public.app_settings (key, value) values ('gift_vouchers', (c || jsonb_build_object('next', n + 1))::text)
    on conflict (key) do update set value = excluded.value;
  return vcode;
end $f$;
revoke all on function private.voucher_next_code() from public, anon, authenticated;

-- the holder of packages bought as gifts until someone uses the voucher (an agency style customer, never on the check in list)
create or replace function private.voucher_holder() returns uuid language plpgsql security definer set search_path = '' as $f$
declare h uuid := (select id from public.customers where 'gift_vouchers' = any (coalesce(tags, '{}')) and is_agency order by created_at limit 1);
begin
  if h is null then
    insert into public.customers (name, is_agency, tags, notes) values ('Gift vouchers, not used yet', true, array['gift_vouchers'],
      'Packages bought as gift vouchers wait here. When a voucher is redeemed, its package moves to the person using it.') returning id into h;
  end if;
  return h;
end $f$;
revoke all on function private.voucher_holder() from public, anon, authenticated;

-- the website order is a gift (the buy function calls this before payment)
create or replace function public.web_pkg_gift(p_order uuid, p_gift jsonb) returns void language plpgsql security definer set search_path = '' as $f$
declare nm text := left(btrim(coalesce(p_gift->>'to_name', '')), 80); em text := lower(left(btrim(coalesce(p_gift->>'to_email', '')), 120));
begin
  if not private.feature('gift_vouchers', true) then raise exception 'Gift vouchers are not available right now.'; end if;
  if char_length(nm) < 2 then raise exception 'Type the name of the person the gift is for.'; end if;
  if em <> '' and em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Check their email, or leave it empty.'; end if;
  update public.web_pkg_orders set gift = jsonb_build_object('to_name', nm, 'to_email', nullif(em, ''), 'message', nullif(left(btrim(coalesce(p_gift->>'message', '')), 300), '')),
    private_req = null where id = p_order and status <> 'paid' and course_id is null;
  if not found then raise exception 'That order cannot be a gift.'; end if;
end $f$;
revoke all on function public.web_pkg_gift(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.web_pkg_gift(uuid, jsonb) to service_role;

-- send (or send again) the voucher email
create or replace function private.voucher_mail(p_id uuid) returns void language plpgsql security definer set search_path = '' as $f$
declare tok text; base text;
begin
  select value into tok from private.sync_settings where key = 'sync_token';
  select value into base from private.sync_settings where key = 'functions_url';
  perform net.http_post(url := coalesce(base, 'https://jijnshwduhgegacfvpkh.supabase.co/functions/v1') || '/voucher',
    body := jsonb_build_object('mode', 'mail', 'id', p_id),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-sync-token', coalesce(tok, '')));
exception when others then null;
end $f$;
revoke all on function private.voucher_mail(uuid) from public, anon, authenticated;

-- paid: make the voucher, park the package with the holder until it is used, no welcome email to the buyer
create or replace function private.web_pkg_gift_paid() returns trigger language plpgsql security definer set search_path = '' as $f$
declare v uuid; vcode text; c jsonb := private.voucher_cfg(); valid date;
begin
  if new.gift is null or new.status <> 'paid' or coalesce(old.status, '') = 'paid' or new.purchase_id is null then return null; end if;
  if exists (select 1 from public.vouchers where order_id = new.id) then return null; end if;
  vcode := private.voucher_next_code();
  valid := private.bkk_today() + make_interval(months => least(greatest(coalesce((c->>'months')::int, 6), 1), 36));
  insert into public.vouchers (code, order_id, purchase_id, package_id, package_name, price_thb, buyer_name, buyer_email, to_name, to_email, message, valid_until)
    values (vcode, new.id, new.purchase_id, new.package_id, new.package_name, new.price_thb, new.name, new.email, new.gift->>'to_name', new.gift->>'to_email', new.gift->>'message', valid)
    returning id into v;
  update public.purchases set customer_id = private.voucher_holder(), starts_on = null, expires_on = null, start_by = valid,
    package_name = package_name || ' (gift voucher ' || vcode || ')' where id = new.purchase_id;
  insert into public.sent_emails (to_email, subject, body, status, campaign) values (new.email, 'No package welcome: bought as a gift voucher ' || vcode, '', 'stopped', 'pkg_welcome:' || new.id);
  perform private.voucher_mail(v);
  return null;
exception when others then
  raise warning 'gift voucher for order %: %', new.id, sqlerrm;  -- never stop the payment
  return null;
end $f$;
revoke all on function private.web_pkg_gift_paid() from public, anon, authenticated;
drop trigger if exists a_web_pkg_gift on public.web_pkg_orders;
create trigger a_web_pkg_gift after update on public.web_pkg_orders for each row execute function private.web_pkg_gift_paid();

-- for the email function: everything on the voucher
create or replace function public.voucher_for_mail(p_id uuid) returns jsonb language sql stable security definer set search_path = '' as $f$
  select jsonb_build_object('code', v.code, 'package', regexp_replace(coalesce(v.package_name, ''), ' \(gift voucher [A-Z0-9]+\)$', ''), 'to_name', v.to_name, 'to_email', v.to_email,
    'buyer_name', v.buyer_name, 'buyer_email', v.buyer_email, 'message', v.message, 'valid_until', v.valid_until, 'status', v.status, 'token', v.token,
    'biz', private.biz_main(), 'contact', public.contact_info(),
    'card', coalesce((select case when value ~ '^\s*\{' then value::jsonb end from public.app_settings where key = 'wallet_card'), '{}'::jsonb),
    'detail', (select concat_ws(', ', case when k.visit_limit is not null then k.visit_limit || case when k.visit_limit = 1 then ' visit' else ' visits' end end,
        case when k.duration_days is not null then k.duration_days || ' days from the first day' end) from public.packages k where k.id = v.package_id))
  from public.vouchers v where v.id = p_id
$f$;
revoke all on function public.voucher_for_mail(uuid) from public, anon, authenticated;
grant execute on function public.voucher_for_mail(uuid) to service_role;

create or replace function public.voucher_mailed(p_id uuid, p_error text) returns void language sql security definer set search_path = '' as $f$
  update public.vouchers set mailed_at = case when p_error is null then now() else mailed_at end, mail_error = p_error where id = p_id
$f$;
revoke all on function public.voucher_mailed(uuid, text) from public, anon, authenticated;
grant execute on function public.voucher_mailed(uuid, text) to service_role;

-- the front desk: list, redeem, send again
create or replace function private.voucher_staff_ok() returns boolean language sql stable security definer set search_path = '' as $f$
  select coalesce(private.staff_role() in ('manager','front_desk','resort'), false)
$f$;

create or replace function public.voucher_list() returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare t date := private.bkk_today();
begin
  if not private.voucher_staff_ok() then raise exception 'Not allowed.'; end if;
  return jsonb_build_object('cfg', private.voucher_cfg(), 'list', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'code', v.code,
      'package', regexp_replace(coalesce(v.package_name, ''), ' \(gift voucher [A-Z0-9]+\)$', ''), 'price', v.price_thb, 'to_name', v.to_name, 'to_email', v.to_email,
      'buyer', v.buyer_name, 'buyer_email', v.buyer_email, 'valid_until', v.valid_until, 'bought', v.created_at, 'mailed', v.mailed_at, 'mail_error', v.mail_error,
      'status', case when v.status = 'active' and v.valid_until < t then 'expired' else v.status end,
      'used_by', (select c.name from public.customers c where c.id = v.redeemed_customer), 'used_at', v.redeemed_at)
    order by v.created_at desc) from public.vouchers v), '[]'::jsonb));
end $f$;
revoke all on function public.voucher_list() from public, anon;
grant execute on function public.voucher_list() to authenticated;

create or replace function public.voucher_redeem(p_code text, p_customer uuid, p_start date default null) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare v public.vouchers; k public.packages; t date := private.bkk_today(); st date;
begin
  if not private.voucher_staff_ok() then raise exception 'Not allowed.'; end if;
  select * into v from public.vouchers where code = upper(btrim(coalesce(p_code, ''))) for update;
  if v.id is null then raise exception 'No voucher with that number.'; end if;
  if v.status = 'redeemed' then raise exception 'This voucher was already used on %.', to_char(v.redeemed_at at time zone private.tz(), 'FMDD Mon YYYY'); end if;
  if v.status <> 'active' then raise exception 'This voucher cannot be used.'; end if;
  if v.valid_until < t then raise exception 'This voucher ran out on %.', to_char(v.valid_until, 'FMDD Mon YYYY'); end if;
  if not exists (select 1 from public.customers where id = p_customer and not coalesce(is_agency, false)) then raise exception 'Choose the person using it.'; end if;
  select * into k from public.packages where id = v.package_id;
  st := case when k.clock = 'purchase' then greatest(coalesce(p_start, t), t) end;
  if st is not null and st > v.valid_until then raise exception 'Start on or before %.', to_char(v.valid_until, 'FMDD Mon YYYY'); end if;
  update public.purchases set customer_id = p_customer, starts_on = st,
    expires_on = case when st is not null and duration_days is not null then st + duration_days - 1 end where id = v.purchase_id;
  update public.vouchers set status = 'redeemed', redeemed_at = now(), redeemed_customer = p_customer, redeemed_by = private.my_staff_id() where id = v.id;
  return jsonb_build_object('ok', true, 'package', regexp_replace(coalesce(v.package_name, ''), ' \(gift voucher [A-Z0-9]+\)$', ''), 'starts', st);
end $f$;
revoke all on function public.voucher_redeem(text, uuid, date) from public, anon;
grant execute on function public.voucher_redeem(text, uuid, date) to authenticated;

create or replace function public.voucher_resend(p_id uuid) returns void language plpgsql security definer set search_path = '' as $f$
begin
  if not private.voucher_staff_ok() then raise exception 'Not allowed.'; end if;
  if not exists (select 1 from public.vouchers where id = p_id) then raise exception 'Voucher not found.'; end if;
  perform private.voucher_mail(p_id);
end $f$;
revoke all on function public.voucher_resend(uuid) from public, anon;
grant execute on function public.voucher_resend(uuid) to authenticated;

-- managers: prefix, next number and months valid
create or replace function public.voucher_cfg_save(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare c jsonb;
begin
  if coalesce(private.staff_role(), '') <> 'manager' then raise exception 'Only a manager can change this.'; end if;
  if coalesce(p->>'prefix', '') !~ '^[A-Za-z]{1,6}$' then raise exception 'The prefix is 1 to 6 letters, for example GV.'; end if;
  if coalesce((p->>'next')::int, 0) < 1 or coalesce((p->>'months')::int, 0) not between 1 and 36 then raise exception 'Check the next number and the months.'; end if;
  c := jsonb_build_object('prefix', upper(p->>'prefix'), 'next', (p->>'next')::int, 'months', (p->>'months')::int);
  insert into public.app_settings (key, value) values ('gift_vouchers', c::text) on conflict (key) do update set value = excluded.value;
  return c;
end $f$;
revoke all on function public.voucher_cfg_save(jsonb) from public, anon;
grant execute on function public.voucher_cfg_save(jsonb) to authenticated;

notify pgrst, 'reload schema';
