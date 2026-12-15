insert into mf.template (ord, phase, kind, name, sql) values (309201, 3, 'patch', 'meal_pay:309201', $TPL$alter table __P__.mp_orders add column if not exists stripe_session text;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309202, 3, 'patch', 'meal_pay:309202', $TPL$alter table __P__.mp_orders add column if not exists paid_at timestamptz;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309203, 3, 'patch', 'meal_pay:309203', $TPL$alter table __P__.mp_orders add column if not exists paid_thb integer;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309204, 3, 'patch', 'meal_pay:309204', $TPL$alter table __P__.mp_orders add column if not exists pay_claimed_at timestamptz;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409201, 4, 'patch', 'meal_pay:409201', $TPL$create or replace function __P__.mp_pay_start(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $f$
declare o __P__.mp_orders; pk text;
begin
  if not __Q__.feature('meal_delivery', false) then raise exception 'Meal plans cannot be paid online right now. WhatsApp us.'; end if;
  select * into o from __P__.mp_orders where id = p_id;
  if o.id is null or o.status = 'cancelled' then raise exception 'That order was not found. Start again.'; end if;
  if o.status = 'paid' or o.paid_at is not null then raise exception 'This order is already paid. Thank you.'; end if;
  if o.status = 'review' then raise exception 'Our team checks this plan first, then sends you a payment link.'; end if;
  if o.created_at < now() - interval '14 days' then raise exception 'That order is too old. WhatsApp us.'; end if;
  if coalesce(o.total_thb, 0) < 20 then raise exception 'There is nothing to pay on this order.'; end if;
  select name into pk from __P__.mp_packages where id = o.package_id;
  return jsonb_build_object('id', o.id, 'number', o.number, 'amount', o.total_thb::int,
    'what', 'Meal plan #' || o.number || ', ' || coalesce(pk, o.days || ' days') || ', ' || o.meals_per_day || ' meals a day'
      || case when o.delivery_thb is null then ' (delivery confirmed separately)' else '' end,
    'email', coalesce(o.email, ''), 'delivery_known', o.delivery_thb is not null);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201201, 11, 'patch', 'meal_pay:1201201', $TPL$revoke all on function __P__.mp_pay_start(uuid) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201202, 11, 'patch', 'meal_pay:1201202', $TPL$grant execute on function __P__.mp_pay_start(uuid) to service_role;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409202, 4, 'patch', 'meal_pay:409202', $TPL$create or replace function __P__.mp_pay_claim(p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $f$
declare o __P__.mp_orders;
begin
  select * into o from __P__.mp_orders where id = p_id;
  if o.id is null or o.status = 'cancelled' then raise exception 'That order was not found. Start again.'; end if;
  if o.status = 'paid' then return jsonb_build_object('paid', true); end if;
  if o.pay_claimed_at is not null then return jsonb_build_object('already', true); end if;
  if o.created_at < now() - interval '14 days' then raise exception 'That order is too old. WhatsApp us.'; end if;
  update __P__.mp_orders set pay_claimed_at = now(), updated_at = now() where id = o.id;
  insert into __P__.notices (kind, customer_id, ref_id, title, detail)
    values ('shop', o.customer_id, o.id, 'Meal plan #' || o.number || ' paid by QR? ' || o.name,
      to_char(o.total_thb, 'FM999,999,990') || ' THB. Check the bank, then mark the order Paid in Meal plans, Orders.' || coalesce(' Phone: ' || o.phone || '.', ''));
  return jsonb_build_object('ok', true);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201203, 11, 'patch', 'meal_pay:1201203', $TPL$revoke all on function __P__.mp_pay_claim(uuid) from public;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201204, 11, 'patch', 'meal_pay:1201204', $TPL$grant execute on function __P__.mp_pay_claim(uuid) to anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409203, 4, 'patch', 'meal_pay:409203', $TPL$create or replace function __P__.mp_pay_status(p_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $f$
  select jsonb_build_object('paid', o.status = 'paid' or o.paid_at is not null, 'claimed', o.pay_claimed_at is not null, 'number', o.number, 'status', o.status)
  from __P__.mp_orders o where o.id = p_id;
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201205, 11, 'patch', 'meal_pay:1201205', $TPL$revoke all on function __P__.mp_pay_status(uuid) from public;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201206, 11, 'patch', 'meal_pay:1201206', $TPL$grant execute on function __P__.mp_pay_status(uuid) to anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409204, 4, 'patch', 'meal_pay:409204', $TPL$create or replace function __Q__.mp_paid(p_id uuid, p_session text, p_amount integer, p_method text) returns void
language plpgsql security definer set search_path = '' as $f$
declare o __P__.mp_orders; cid uuid; v uuid;
begin
  select * into o from __P__.mp_orders where id = p_id for update;
  if o.id is null then return; end if;
  cid := o.customer_id;
  if cid is null then
    select id into cid from __P__.customers where o.email is not null and o.email <> '' and lower(email) = lower(o.email) order by created_at desc limit 1;
    if cid is null and coalesce(o.phone, '') <> '' then select id into cid from __P__.customers where phone = o.phone order by created_at desc limit 1; end if;
    if cid is null then insert into __P__.customers (name, email, phone, lead_source) values (coalesce(nullif(o.name, ''), 'Meal plan customer'), nullif(lower(o.email), ''), o.phone, 'Website') returning id into cid; end if;
  end if;
  update __P__.mp_orders set customer_id = cid, stripe_session = p_session, paid_at = now(), paid_thb = coalesce(paid_thb, 0) + p_amount,
    status = case when status in ('new', 'confirmed') then 'paid' else status end, updated_at = now() where id = o.id;
  v := __Q__.pay_insert(cid, null, null, null, p_amount, coalesce(p_method, 'stripe'), null, 'Meal plan #' || o.number || ' paid online');
  update __P__.payments set stripe_session = p_session where id = v;
  insert into __P__.notices (kind, customer_id, ref_id, title, detail)
    values ('shop', cid, o.id, 'Meal plan paid: ' || o.name || ', #' || o.number,
      to_char(p_amount, 'FM999,999,990') || ' THB paid online. Starts ' || coalesce(to_char(o.start_on, 'FMDy FMDD Mon'), 'when agreed') || coalesce(', ' || o.zone, '') || '.'
      || case when o.delivery_thb is null then ' Delivery is not paid yet: agree the Grab price with them.' else '' end || coalesce(' Phone: ' || o.phone || '.', ''));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201207, 11, 'patch', 'meal_pay:1201207', $TPL$revoke all on function __Q__.mp_paid(uuid, text, integer, text) from public, anon, authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'meal_pay:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
