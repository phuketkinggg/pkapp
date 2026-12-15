-- Meal plan delivery, step 2a (feature meal_delivery): orders from the meal plans website.
-- The customer builds a plan (or picks set meals, or builds their own) on meals.html and sends it with their details.
-- It lands as an order to confirm: staff check it, agree the start date and delivery, and send the payment link.
-- A business can ask for checks (setting review_checks): then anyone under 18, pregnant, or with a medical condition goes to review first. Off by default.
-- Prices are worked out again here from the components, never taken from the page.

create table if not exists public.mp_orders (
  id uuid primary key default gen_random_uuid(),
  number serial,
  status text not null default 'new' check (status in ('new','review','confirmed','paid','cancelled')),
  customer_id uuid references public.customers (id) on delete set null,
  name text not null,
  email text,
  phone text,
  intake jsonb not null default '{}'::jsonb,
  kind text not null default 'plan' check (kind in ('plan','set','custom','mixed')),
  program text,
  package_id uuid references public.mp_packages (id) on delete set null,
  days int not null default 1,
  meals_per_day int not null default 3,
  start_on date,
  zone text,
  address text,
  window_text text,
  meals jsonb not null default '[]'::jsonb,
  addons jsonb not null default '[]'::jsonb,
  meals_thb numeric not null default 0,
  discount_thb numeric not null default 0,
  delivery_thb numeric,
  total_thb numeric not null default 0,
  review_reason text,
  note text,
  staff_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists mp_orders_status on public.mp_orders (status, created_at desc);
alter table public.mp_orders enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'mp_orders' and policyname = 'mp_orders_rw') then
    create policy mp_orders_rw on public.mp_orders for all to authenticated using (private.mp_staff()) with check (private.mp_staff()); end if;
end $$;
grant select, insert, update, delete on public.mp_orders to authenticated;

-- p: {name, email, phone, intake:{sex, age, height, weight, activity, goal, meals_per_day, likes, dislikes, allergies, medical, pregnant},
--     kind, program, package_id, start_on, zone, address, window, note,
--     meals: [{day, slot, name, parts:[{c, x}]}] (one day's or every day's meals), addons: [{c, qty}] per day}
create or replace function public.mp_request(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare v_name text := left(btrim(coalesce(p->>'name', '')), 80); v_email text := lower(left(btrim(coalesce(p->>'email', '')), 120));
  v_phone text := nullif(left(btrim(coalesce(p->>'phone', '')), 30), ''); i jsonb := coalesce(p->'intake', '{}'::jsonb);
  pk public.mp_packages%rowtype; v_days int; v_mpd int; m jsonb; t jsonb; meals jsonb := '[]'::jsonb; per_day numeric := 0; addons numeric := 0;
  sub numeric; disc numeric; z jsonb; v_fee numeric; reasons text[] := '{}'; v_cust uuid; o public.mp_orders%rowtype; a jsonb; c public.mp_components%rowtype;
begin
  if not private.feature('meal_delivery', false) then raise exception 'Meal plans are not taking orders right now.'; end if;
  if v_name = '' then raise exception 'Type your name.'; end if;
  if v_phone is null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Give us a phone number or an email so we can confirm.'; end if;
  if (select count(*) from public.mp_orders where created_at > now() - interval '10 minutes') > 20 then raise exception 'Lots of orders right now. Try again in a few minutes.'; end if;
  select * into pk from public.mp_packages where id = nullif(p->>'package_id', '')::uuid and active;
  v_days := coalesce(pk.days, 1);
  v_mpd := least(greatest(coalesce((i->>'meals_per_day')::int, 3), 1), 6);
  if jsonb_typeof(p->'meals') <> 'array' or jsonb_array_length(p->'meals') = 0 then raise exception 'Choose your meals first.'; end if;
  if jsonb_array_length(p->'meals') > 200 then raise exception 'That is too many meals for one order. Message us.'; end if;
  -- price every meal again from the components
  for m in select * from jsonb_array_elements(p->'meals') loop
    t := private.mp_totals(m->'parts');
    if not coalesce((t->>'available')::boolean, false) or jsonb_array_length(coalesce(m->'parts', '[]'::jsonb)) = 0 then raise exception 'Something in your plan is no longer on the menu. Refresh the page.'; end if;
    if exists (select 1 from jsonb_array_elements(m->'parts') e where coalesce((e->>'x')::numeric, 1) not between 0.25 and 3) then raise exception 'A portion size is not allowed.'; end if;
    meals := meals || jsonb_build_array(jsonb_build_object('day', coalesce((m->>'day')::int, 1), 'slot', coalesce((m->>'slot')::int, 1),
      'name', left(coalesce(nullif(btrim(m->>'name'), ''), 'Meal'), 80), 'parts', m->'parts') || (t - 'available'));
  end loop;
  -- meals given for fewer days than the package repeat over the package
  sub := round((select sum((x->>'price')::numeric) from jsonb_array_elements(meals) x)
       * greatest(1, v_days::numeric / greatest(1, (select count(distinct x->>'day') from jsonb_array_elements(meals) x))));
  for a in select * from jsonb_array_elements(case when jsonb_typeof(p->'addons') = 'array' then p->'addons' else '[]'::jsonb end) loop
    select * into c from public.mp_components where id = (a->>'c')::uuid and active;
    if c.id is not null then addons := addons + c.price_thb * least(greatest(coalesce((a->>'qty')::int, 1), 1), 5) * v_days; end if;
  end loop;
  sub := sub + addons;
  disc := round(sub * coalesce(pk.discount, 0));
  select x into z from jsonb_array_elements(coalesce(private.mp_settings()->'zones', '[]'::jsonb)) x where x->>'name' = p->>'zone' limit 1;
  v_fee := case when z is null then null when z->>'fee' is null then null else (z->>'fee')::numeric * v_days end;
  -- checks before payment, only for a business that asks for them (Meal plans, Website and delivery, setting review_checks)
  if coalesce((private.mp_settings()->>'review_checks')::boolean, false) then
  if coalesce((i->>'age')::int, 99) < 18 then reasons := reasons || 'Under 18'::text; end if;
  if coalesce((i->>'pregnant')::boolean, false) then reasons := reasons || 'Pregnant or breastfeeding'::text; end if;
  if nullif(btrim(coalesce(i->>'medical', '')), '') is not null then reasons := reasons || ('Medical: ' || left(i->>'medical', 120)); end if;
  if coalesce((i->>'below_floor')::boolean, false) then reasons := reasons || 'Calories would be below the safe minimum'::text; end if;
  end if;
  if v_email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    select id into v_cust from public.customers where lower(email) = v_email and not coalesce(is_agency, false) order by created_at limit 1; end if;
  insert into public.mp_orders (status, customer_id, name, email, phone, intake, kind, program, package_id, days, meals_per_day, start_on, zone, address, window_text,
      meals, addons, meals_thb, discount_thb, delivery_thb, total_thb, review_reason, note)
    values (case when array_length(reasons, 1) > 0 then 'review' else 'new' end, v_cust, v_name, nullif(v_email, ''), v_phone, i,
      case when p->>'kind' in ('plan','set','custom','mixed') then p->>'kind' else 'plan' end, nullif(p->>'program', ''), pk.id, v_days, v_mpd,
      case when (p->>'start_on') ~ '^\d{4}-\d{2}-\d{2}$' then (p->>'start_on')::date end, nullif(left(p->>'zone', 60), ''), nullif(left(p->>'address', 300), ''),
      nullif(left(p->>'window', 60), ''), meals, coalesce(p->'addons', '[]'::jsonb), sub, disc, v_fee, sub - disc + coalesce(v_fee, 0),
      nullif(array_to_string(reasons, '. '), ''), nullif(left(btrim(coalesce(p->>'note', '')), 500), ''))
    returning * into o;
  insert into public.notices (kind, customer_id, ref_id, title, detail)
    values ('shop', v_cust, o.id, 'Meal plan order #' || o.number || ', ' || v_name || case when o.status = 'review' then ' (to review)' else '' end,
      coalesce(pk.name, v_days || ' days') || ', ' || v_mpd || ' meals a day. ' || to_char(o.total_thb, 'FM999,999,990') || ' THB. ' ||
      coalesce(o.review_reason || '. ', '') || 'Confirm it in Meal plans, Orders.');
  return jsonb_build_object('id', o.id, 'number', o.number, 'status', o.status, 'meals', sub, 'discount', disc, 'delivery', v_fee, 'total', o.total_thb);
end $f$;
revoke all on function public.mp_request(jsonb) from public;
grant execute on function public.mp_request(jsonb) to anon, authenticated;
