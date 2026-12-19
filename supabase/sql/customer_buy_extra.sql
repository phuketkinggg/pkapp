-- In the customer app: order a package's extra with it, at the extra's price with that package (its special price if it has one).
-- Only right after ordering the main package, and only an extra that package offers.
create or replace function public.customer_buy_extra(p_main uuid, p_extra uuid) returns uuid
language plpgsql security definer set search_path to '' as $f$
declare c public.customers; k public.packages; v_today date := (now() at time zone private.tz())::date; v_price numeric; v_id uuid;
begin
  select * into c from public.customers where id = private.customer_id();
  if c.id is null then raise exception 'Finish setting up your account first.'; end if;
  if not (p_extra = any (private.package_addon_ids(p_main))) then raise exception 'That extra cannot be added to this package.'; end if;
  if not exists (select 1 from public.purchases p where p.customer_id = c.id and p.package_id = p_main and p.ordered_in_app and not p.cancelled
                 and p.created_at > now() - interval '15 minutes') then
    raise exception 'Order the package first, then add the extra.'; end if;
  select * into k from public.packages where id = p_extra and active;
  if k.id is null then raise exception 'That extra is not on sale.'; end if;
  v_price := private.addon_price(p_main, p_extra);
  insert into public.purchases (customer_id, package_id, package_name, price_thb, price_group, paid, purchased_on, covers, times,
                                visit_limit, visits_left, per_week_limit, duration_days, start_by, starts_on, expires_on, ordered_in_app)
  values (c.id, k.id, k.name, round(v_price), c.price_group, false, v_today, k.covers, k.times,
          k.visit_limit, k.visit_limit, k.per_week_limit, k.duration_days,
          case when k.start_within_days is not null then v_today + k.start_within_days end,
          case when k.clock = 'purchase' then v_today end,
          case when k.clock = 'purchase' and k.duration_days is not null then v_today + k.duration_days - 1 end,
          true)
  returning id into v_id;
  return v_id;
end $f$;
revoke all on function public.customer_buy_extra(uuid, uuid) from public, anon;
grant execute on function public.customer_buy_extra(uuid, uuid) to authenticated;
