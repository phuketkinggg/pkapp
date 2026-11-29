-- Change a package (feature purchase_change, on by default).
-- On a customer's package: Change package, pick another one. When the new one costs less, the difference goes back:
-- to their card through Stripe when they paid online (the package-change function does that), or by cash or transfer.
-- When it costs more, the package shows the rest to pay. Days and visits follow the new package; visits already used still count.
-- A manager PIN every time, like a refund.

-- the packages it can change to, with what goes back or what is still to pay
create or replace function public.purchase_change_options(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare k public.purchases; paid int;
begin
  if not private.is_desk() then raise exception 'Not allowed.'; end if;
  select * into k from public.purchases where id = p_id;
  if k.id is null then raise exception 'That package is not there any more.'; end if;
  if k.refunded_at is not null or coalesce(k.cancelled, false) then raise exception 'That package was refunded or cancelled.'; end if;
  paid := greatest(private.refundable(p_id, null), 0);
  return jsonb_build_object('name', k.package_name, 'price', k.price_thb, 'paid', paid,
    'online', exists (select 1 from public.payments y where y.purchase_id = k.id and y.stripe_session like 'cs_%' and not coalesce(y.voided, false) and y.amount_thb > 0),
    'options', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'price', x.price_thb,
        'back', greatest(least(paid, coalesce(k.price_thb, 0)) - x.price_thb, 0), 'owe', greatest(x.price_thb - paid, 0)) order by x.name)
      from public.packages x where x.active and x.price_thb is not null and x.id is distinct from k.package_id
        and not coalesce(x.covers, '{}') <@ array['Meals']::text[]), '[]'::jsonb));
end $f$;
revoke all on function public.purchase_change_options(uuid) from public, anon;
grant execute on function public.purchase_change_options(uuid) to authenticated;

-- change it (p_dry: only check and say what goes back)
create or replace function public.purchase_change(p_id uuid, p_package uuid, p_pin text, p_reason text, p_method text default 'cash', p_dry boolean default false, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $f$
declare k public.purchases; x public.packages; who uuid; why text := btrim(coalesce(p_reason, '')); paid int; back int; used int; cn text;
begin
  if not private.is_desk() then raise exception 'Not allowed.'; end if;
  if not private.feature('purchase_change', true) then raise exception 'Switched off in Settings, Features.'; end if;
  who := private.manager_pin(p_pin);
  if why = '' then raise exception 'Say why it is changed.'; end if;
  select * into k from public.purchases where id = p_id for update;
  if k.id is null then raise exception 'That package is not there any more.'; end if;
  if k.refunded_at is not null or coalesce(k.cancelled, false) then raise exception 'That package was refunded or cancelled.'; end if;
  select * into x from public.packages where id = p_package and active;
  if x.id is null or x.price_thb is null then raise exception 'Choose the package to change to.'; end if;
  paid := greatest(private.refundable(p_id, null), 0);
  back := greatest(least(paid, coalesce(k.price_thb, 0)) - x.price_thb, 0);
  if p_dry then
    return jsonb_build_object('back', back, 'owe', greatest(x.price_thb - paid, 0), 'new', x.name,
      'session', (select split_part(y.stripe_session, ':', 1) from public.payments y where y.purchase_id = k.id and y.stripe_session like 'cs_%' and not coalesce(y.voided, false) and y.amount_thb > 0 order by y.created_at limit 1));
  end if;
  used := case when k.visit_limit is not null then greatest(k.visit_limit - coalesce(k.visits_left, k.visit_limit), 0) end;
  update public.purchases set package_id = x.id, package_name = x.name, price_thb = x.price_thb, covers = coalesce(x.covers, '{}'), times = x.times,
    visit_limit = x.visit_limit, visits_left = case when x.visit_limit is not null then greatest(x.visit_limit - coalesce(used, 0), 0) end,
    per_week_limit = x.per_week_limit, duration_days = x.duration_days,
    expires_on = case when k.starts_on is not null and x.duration_days is not null then k.starts_on + x.duration_days - 1 else k.expires_on end
  where id = k.id;
  if back > 0 then
    perform private.pay_insert(k.customer_id, k.id, null, null, -back, coalesce(nullif(p_method, ''), 'cash'), private.bkk_today(),
      'Changed from ' || k.package_name || ' to ' || x.name || ': ' || why || coalesce('. ' || nullif(p_note, ''), ''));
  end if;
  select name into cn from public.customers where id = k.customer_id;
  insert into public.notices (kind, customer_id, ref_id, title, detail)
    values ('refund', k.customer_id, k.id, 'Package changed: ' || coalesce(cn, 'a customer'),
      k.package_name || ' changed to ' || x.name || '. ' || case when back > 0 then to_char(back, 'FM999,999,990') || ' THB back' || case when p_method = 'stripe' then ' to their card' else '' end || '. ' else '' end || why);
  return jsonb_build_object('ok', true, 'back', back, 'new', x.name, 'owe', greatest(x.price_thb - paid, 0), 'by', who);
end $f$;
revoke all on function public.purchase_change(uuid, uuid, text, text, text, boolean, text) from public, anon;
grant execute on function public.purchase_change(uuid, uuid, text, text, text, boolean, text) to authenticated;

notify pgrst, 'reload schema';
