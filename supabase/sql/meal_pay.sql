-- Paying for a meal plan when ordering (feature meal_delivery): by card through Stripe (the buy edge function, mode mealplan),
-- or by Thai QR to the business PromptPay account, where the customer taps I have paid and the team checks the bank.
-- Orders that need checking first (status review) cannot be paid until the team confirms them.
-- The amount is always the order's own total from the database. A Grab delivery fee not known yet is settled later.

alter table public.mp_orders add column if not exists stripe_session text;
alter table public.mp_orders add column if not exists paid_at timestamptz;
alter table public.mp_orders add column if not exists paid_thb integer;
alter table public.mp_orders add column if not exists pay_claimed_at timestamptz;

-- for the buy edge function (service role only): what to charge for an order
create or replace function public.mp_pay_start(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $f$
declare o public.mp_orders; pk text;
begin
  if not private.feature('meal_delivery', false) then raise exception 'Meal plans cannot be paid online right now. WhatsApp us.'; end if;
  select * into o from public.mp_orders where id = p_id;
  if o.id is null or o.status = 'cancelled' then raise exception 'That order was not found. Start again.'; end if;
  if o.status = 'paid' or o.paid_at is not null then raise exception 'This order is already paid. Thank you.'; end if;
  if o.status = 'review' then raise exception 'Our team checks this plan first, then sends you a payment link.'; end if;
  if o.created_at < now() - interval '14 days' then raise exception 'That order is too old. WhatsApp us.'; end if;
  if coalesce(o.total_thb, 0) < 20 then raise exception 'There is nothing to pay on this order.'; end if;
  select name into pk from public.mp_packages where id = o.package_id;
  return jsonb_build_object('id', o.id, 'number', o.number, 'amount', o.total_thb::int,
    'what', 'Meal plan #' || o.number || ', ' || coalesce(pk, o.days || ' days') || ', ' || o.meals_per_day || ' meals a day'
      || case when o.delivery_thb is null then ' (delivery confirmed separately)' else '' end,
    'email', coalesce(o.email, ''), 'delivery_known', o.delivery_thb is not null);
end $f$;
revoke all on function public.mp_pay_start(uuid) from public, anon, authenticated;
grant execute on function public.mp_pay_start(uuid) to service_role;

-- the customer says they paid by QR: the team gets a notice to check the bank, then marks the order paid
create or replace function public.mp_pay_claim(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $f$
declare o public.mp_orders;
begin
  select * into o from public.mp_orders where id = p_id;
  if o.id is null or o.status = 'cancelled' then raise exception 'That order was not found. Start again.'; end if;
  if o.status = 'paid' then return jsonb_build_object('paid', true); end if;
  if o.pay_claimed_at is not null then return jsonb_build_object('already', true); end if;
  if o.created_at < now() - interval '14 days' then raise exception 'That order is too old. WhatsApp us.'; end if;
  update public.mp_orders set pay_claimed_at = now(), updated_at = now() where id = o.id;
  insert into public.notices (kind, customer_id, ref_id, title, detail)
    values ('shop', o.customer_id, o.id, 'Meal plan #' || o.number || ' paid by QR? ' || o.name,
      to_char(o.total_thb, 'FM999,999,990') || ' THB. Check the bank, then mark the order Paid in Meal plans, Orders.' || coalesce(' Phone: ' || o.phone || '.', ''));
  return jsonb_build_object('ok', true);
end $f$;
revoke all on function public.mp_pay_claim(uuid) from public;
grant execute on function public.mp_pay_claim(uuid) to anon, authenticated;

-- after paying, the page asks if it went through
create or replace function public.mp_pay_status(p_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $f$
  select jsonb_build_object('paid', o.status = 'paid' or o.paid_at is not null, 'claimed', o.pay_claimed_at is not null, 'number', o.number, 'status', o.status)
  from public.mp_orders o where o.id = p_id;
$f$;
revoke all on function public.mp_pay_status(uuid) from public;
grant execute on function public.mp_pay_status(uuid) to anon, authenticated;

-- Stripe confirmed the payment (stripe_record, kind mealplan): the order is paid, the money is recorded on the customer
create or replace function private.mp_paid(p_id uuid, p_session text, p_amount integer, p_method text) returns void
language plpgsql security definer set search_path = '' as $f$
declare o public.mp_orders; cid uuid; v uuid;
begin
  select * into o from public.mp_orders where id = p_id for update;
  if o.id is null then return; end if;
  cid := o.customer_id;
  if cid is null then
    select id into cid from public.customers where o.email is not null and o.email <> '' and lower(email) = lower(o.email) order by created_at desc limit 1;
    if cid is null and coalesce(o.phone, '') <> '' then select id into cid from public.customers where phone = o.phone order by created_at desc limit 1; end if;
    if cid is null then insert into public.customers (name, email, phone, lead_source) values (coalesce(nullif(o.name, ''), 'Meal plan customer'), nullif(lower(o.email), ''), o.phone, 'Website') returning id into cid; end if;
  end if;
  update public.mp_orders set customer_id = cid, stripe_session = p_session, paid_at = now(), paid_thb = coalesce(paid_thb, 0) + p_amount,
    status = case when status in ('new', 'confirmed') then 'paid' else status end, updated_at = now() where id = o.id;
  v := private.pay_insert(cid, null, null, null, p_amount, coalesce(p_method, 'stripe'), null, 'Meal plan #' || o.number || ' paid online');
  update public.payments set stripe_session = p_session where id = v;
  insert into public.notices (kind, customer_id, ref_id, title, detail)
    values ('shop', cid, o.id, 'Meal plan paid: ' || o.name || ', #' || o.number,
      to_char(p_amount, 'FM999,999,990') || ' THB paid online. Starts ' || coalesce(to_char(o.start_on, 'FMDy FMDD Mon'), 'when agreed') || coalesce(', ' || o.zone, '') || '.'
      || case when o.delivery_thb is null then ' Delivery is not paid yet: agree the Grab price with them.' else '' end || coalesce(' Phone: ' || o.phone || '.', ''));
end $f$;
revoke all on function private.mp_paid(uuid, text, integer, text) from public, anon, authenticated;

-- stripe_record learns the kind mealplan. It is edited in place, so it works on every version of it; skipped where it is missing or already done.
do $$ declare src text; begin
  select pg_get_functiondef('public.stripe_record(text,text,uuid,integer,text)'::regprocedure) into src;
  if src is null or src like '%''mealplan''%' then return; end if;
  if src not like '%elsif p_kind = ''ticket'' then%' and src not like '%elsif p_kind = ''webpkg'' then%' then raise notice 'stripe_record has no place for mealplan here, skipped'; return; end if;
  src := regexp_replace(src, '(elsif p_kind = ''(ticket|webpkg)'' then)', 'elsif p_kind = ''mealplan'' then' || chr(10) || '    perform private.mp_paid(p_id, p_session, p_amount, p_method);' || chr(10) || '  \1');
  src := replace(src, 'or exists (select 1 from public.web_pkg_orders where stripe_session = p_session)', 'or exists (select 1 from public.web_pkg_orders where stripe_session = p_session) or exists (select 1 from public.mp_orders where stripe_session = p_session)');
  execute src;
  if (select pg_get_functiondef('public.stripe_record(text,text,uuid,integer,text)'::regprocedure)) not like '%private.mp_paid(%' then raise exception 'stripe_record was not updated'; end if;
end $$;

-- the card fee on a meal plan goes on the customer and on the stay business (the cafe), like cafe purchases
do $$ declare src text; begin
  select pg_get_functiondef('public.stripe_fee_record(text,text,uuid,integer)'::regprocedure) into src;
  if src is null or src like '%''mealplan''%' then return; end if;
  if src not like '%elsif p_kind = ''webpkg'' then%' then raise notice 'stripe_fee_record has no place for mealplan here, skipped'; return; end if;
  src := replace(src, 'elsif p_kind = ''webpkg'' then', 'elsif p_kind = ''mealplan'' then' || chr(10) || '    select customer_id into cid from public.mp_orders where id = p_id; biz := private.biz_stay();' || chr(10) || '  elsif p_kind = ''webpkg'' then');
  execute src;
  if (select pg_get_functiondef('public.stripe_fee_record(text,text,uuid,integer)'::regprocedure)) not like '%''mealplan''%' then raise exception 'stripe_fee_record was not updated'; end if;
end $$;

-- mp_request also returns the order id, so the meal plans page can start the payment (edited in place; skipped where done or missing)
do $$ declare src text; begin
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'mp_request';
  if src is null or src like '%''id'', o.id, ''number'', o.number%' then return; end if;
  src := replace(src, 'return jsonb_build_object(''number'', o.number,', 'return jsonb_build_object(''id'', o.id, ''number'', o.number,');
  execute src;
end $$;

-- checks before payment (under 18, pregnant, medical) only when the business turns on review_checks; off by default (edited in place)
do $$ declare src text; begin
  select pg_get_functiondef(p.oid) into src from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'mp_request';
  if src is null or src like '%review_checks%' or src not like '%if coalesce((i->>''age'')::int, 99) < 18 then%' then return; end if;
  src := replace(src, 'if coalesce((i->>''age'')::int, 99) < 18 then', 'if coalesce((private.mp_settings()->>''review_checks'')::boolean, false) then' || chr(10) || '  if coalesce((i->>''age'')::int, 99) < 18 then');
  src := replace(src, 'reasons := reasons || ''Calories would be below the safe minimum''::text; end if;', 'reasons := reasons || ''Calories would be below the safe minimum''::text; end if;' || chr(10) || '  end if;');
  execute src;
end $$;
