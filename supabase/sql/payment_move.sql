-- Payments on the customer page (feature cust_payments): every payment a customer made, what it was for, how and who took it,
-- and a Move button for managers: put a payment on another package of theirs, or on a new package (for example a private paid
-- as a one-off that was really a 10 pack). The private it was paid against can come out of the new package.

create or replace function public.customer_payments(p_customer uuid) returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
begin
  if not private.is_desk() then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', y.id, 'at', y.at, 'day', y.day, 'amount', y.amount_thb, 'method', y.method, 'voided', y.voided, 'note', y.note,
      'by', (select s.name from public.staff s where s.id = y.by_staff), 'purchase_id', y.purchase_id, 'private_id', y.private_id, 'stay_id', y.stay_id, 'rental_id', y.rental_id,
      'what', case when y.purchase_id is not null then (select x.package_name from public.purchases x where x.id = y.purchase_id)
                   when y.private_id is not null then (select 'Private ' || to_char(p.date, 'DD Mon') || ' ' || to_char(p.start_time, 'HH24:MI') from public.privates p where p.id = y.private_id)
                   when y.stay_id is not null then 'Room bill'
                   when y.rental_id is not null then 'Rental' else coalesce(y.note, 'Payment') end) order by y.at desc)
    from (select * from public.payments where customer_id = p_customer order by at desc limit 100) y), '[]'::jsonb);
end $f$;
revoke all on function public.customer_payments(uuid) from public, anon;
grant execute on function public.customer_payments(uuid) to authenticated;

-- p: {"purchase_id": an existing package of theirs} or {"package_id": a package to sell now, "private_too": true}
create or replace function public.payment_move(p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare me public.staff; y public.payments; k public.packages; pu public.purchases; v_new uuid; v_old_pur uuid; v_old_priv uuid; s int; pr public.privates;
begin
  if not private.feature('cust_payments', true) then raise exception 'Payments on the customer page are switched off (Settings, Features).'; end if;
  select * into me from public.staff where user_id = auth.uid() and active and role in ('manager','admin') limit 1;
  if me.id is null then raise exception 'Only managers can move a payment.'; end if;
  select * into y from public.payments where id = p_id for update;
  if y.id is null then raise exception 'That payment is gone.'; end if;
  if y.voided then raise exception 'This payment was removed. It cannot be moved.'; end if;
  if y.stay_id is not null or y.rental_id is not null then raise exception 'Payments for rooms and rentals are moved from the room bill or the rental.'; end if;
  v_old_pur := y.purchase_id; v_old_priv := y.private_id;
  if nullif(p->>'purchase_id', '') is not null then
    select * into pu from public.purchases where id = (p->>'purchase_id')::uuid;
    if pu.id is null or pu.customer_id is distinct from y.customer_id then raise exception 'Choose one of this customer''s packages.'; end if;
    v_new := pu.id;
  elsif nullif(p->>'package_id', '') is not null then
    select * into k from public.packages where id = (p->>'package_id')::uuid;
    if k.id is null then raise exception 'Choose a package.'; end if;
    -- made unpaid, then the payment moves onto it (a paid new package would take a second payment)
    insert into public.purchases (customer_id, package_id, package_name, price_thb, paid, paid_thb, method, covers, visit_limit, duration_days, purchased_on, price_group, fee_thb, tax_thb, sold_by, used_before, ordered_in_app, cancelled)
      values (y.customer_id, k.id, k.name, coalesce(nullif(p->>'price', '')::int, k.price_thb), false, 0, y.method, k.covers, k.visit_limit, k.duration_days, y.day,
        coalesce((select price_group from public.customers where id = y.customer_id), 'standard'), 0, 0, y.by_staff, 0, false, false)
      returning id into v_new;
  else raise exception 'Choose where the payment goes.'; end if;
  if v_new = v_old_pur then return jsonb_build_object('ok', true, 'purchase_id', v_new); end if;
  update public.payments set purchase_id = v_new, private_id = null where id = y.id;
  -- the package it left: paid again from what is still on it
  if v_old_pur is not null then
    select coalesce(sum(amount_thb), 0) into s from public.payments where purchase_id = v_old_pur and not voided;
    update public.purchases set paid_thb = s, paid = (s >= price_thb) where id = v_old_pur;
  end if;
  -- the private it was paid against: comes out of the package now, when it covers privates
  if v_old_priv is not null then
    select * into pr from public.privates where id = v_old_priv;
    select * into pu from public.purchases where id = v_new;
    if coalesce((p->>'private_too')::boolean, true) and 'Privates' = any (pu.covers) and pu.visit_limit is not null and pr.purchase_id is null then
      update public.privates set purchase_id = v_new, paid = true, price_thb = round((pu.price_thb - coalesce(pu.fee_thb, 0) - coalesce(pu.tax_thb, 0))::numeric / pu.visit_limit) where id = pr.id;
    elsif not exists (select 1 from public.payments where private_id = pr.id and not voided) and pr.purchase_id is null then
      update public.privates set paid = false where id = pr.id;
    end if;
  end if;
  return jsonb_build_object('ok', true, 'purchase_id', v_new);
end $f$;
revoke all on function public.payment_move(uuid, jsonb) from public, anon;
grant execute on function public.payment_move(uuid, jsonb) to authenticated;
notify pgrst, 'reload schema';
