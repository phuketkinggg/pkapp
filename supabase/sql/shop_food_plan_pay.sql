-- Pay with a food plan at the till (feature food_plans): the customer has a food plan today (breakfast, a meal plan), staff ring up
-- what they order and tap Food plan. The kitchen gets it as normal, stock goes down, and the sale is kept on the customer at 0 THB
-- (the whole price as a "Food plan: <name>" discount, no PIN), because the plan was paid for when it was bought.
do $c$
declare d text;
begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'public.shop_orders'::regclass and conname = 'shop_orders_method_check';
  if d is not null and position('''plan''' in d) = 0 then
    alter table public.shop_orders drop constraint shop_orders_method_check;
    execute 'alter table public.shop_orders add constraint shop_orders_method_check ' || replace(d, '::text])', '::text, ''plan''::text])');
  end if;
end $c$;
do $m$
declare r regprocedure; f text; g text;
begin
  r := to_regprocedure('public.shop_sell(jsonb)');
  if r is null then raise notice 'shop_sell missing, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('Food plan: ' in f) > 0 then return; end if;
  g := regexp_replace(f, $r$if m not in \(([^)]*)\) then raise exception 'Choose how they pay\.'; end if;$r$, $s$if m not in (\1,'plan') then raise exception 'Choose how they pay.'; end if;$s$);
  g := replace(g, $s$sub int := 0; disc int := greatest(coalesce((p->>'discount')::int, 0), 0); tot int;$s$, $s$sub int := 0; disc int := greatest(coalesce((p->>'discount')::int, 0), 0); tot int; fp_name text;$s$);
  g := replace(g, $s$  if disc > sub then raise exception 'The discount is more than the sale.'; end if;$s$,
    $s$  if m = 'plan' then
    if cust is null then raise exception 'Choose the customer with the food plan.'; end if;
    select name into fp_name from public.food_plans where customer_id = cust and not coalesce(removed, false)
      and starts_on <= (now() at time zone 'Asia/Bangkok')::date and (ends_on is null or ends_on >= (now() at time zone 'Asia/Bangkok')::date)
      order by created_at desc limit 1;
    if fp_name is null then raise exception 'They have no food plan today.'; end if;
    disc := sub; p := p || jsonb_build_object('discount_reason', 'Food plan: ' || fp_name);
  end if;
  if disc > sub then raise exception 'The discount is more than the sale.'; end if;$s$);
  g := replace(g, $s$if disc > 0 and oid is null then appr := private.shop_approver($s$, $s$if disc > 0 and oid is null and m <> 'plan' then appr := private.shop_approver($s$);
  if position('Food plan: ' in g) = 0 or position('''plan'')' in g) = 0 or position('m <> ''plan''' in g) = 0 then raise notice 'shop_sell: older version, skipped'; return; end if;
  execute g;
end $m$;
notify pgrst, 'reload schema';
