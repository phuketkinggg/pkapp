insert into mf.template (ord, phase, kind, name, sql) values (308301, 3, 'patch', 'meal_requests:308301', $TPL$create table if not exists __P__.mp_orders (
  id uuid primary key default gen_random_uuid(),
  number serial,
  status text not null default 'new' check (status in ('new','review','confirmed','paid','cancelled')),
  customer_id uuid references __P__.customers (id) on delete set null,
  name text not null,
  email text,
  phone text,
  intake jsonb not null default '{}'::jsonb,
  kind text not null default 'plan' check (kind in ('plan','set','custom','mixed')),
  program text,
  package_id uuid references __P__.mp_packages (id) on delete set null,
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
);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1007201, 10, 'patch', 'meal_requests:1007201', $TPL$create index if not exists mp_orders_status on __P__.mp_orders (status, created_at desc);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (308302, 3, 'patch', 'meal_requests:308302', $TPL$alter table __P__.mp_orders enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1007202, 10, 'patch', 'meal_requests:1007202', $TPL$do $$ begin
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'mp_orders' and policyname = 'mp_orders_rw') then
    create policy mp_orders_rw on __P__.mp_orders for all to authenticated using (__Q__.mp_staff()) with check (__Q__.mp_staff()); end if;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200701, 11, 'patch', 'meal_requests:1200701', $TPL$grant select, insert, update, delete on __P__.mp_orders to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408501, 4, 'patch', 'meal_requests:408501', $TPL$create or replace function __P__.mp_request(p jsonb) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare v_name text := left(btrim(coalesce(p->>'name', '')), 80); v_email text := lower(left(btrim(coalesce(p->>'email', '')), 120));
  v_phone text := nullif(left(btrim(coalesce(p->>'phone', '')), 30), ''); i jsonb := coalesce(p->'intake', '{}'::jsonb);
  pk __P__.mp_packages%rowtype; v_days int; v_mpd int; m jsonb; t jsonb; meals jsonb := '[]'::jsonb; per_day numeric := 0; addons numeric := 0;
  sub numeric; disc numeric; z jsonb; v_fee numeric; reasons text[] := '{}'; v_cust uuid; o __P__.mp_orders%rowtype; a jsonb; c __P__.mp_components%rowtype;
begin
  if not __Q__.feature('meal_delivery', false) then raise exception 'Meal plans are not taking orders right now.'; end if;
  if v_name = '' then raise exception 'Type your name.'; end if;
  if v_phone is null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Give us a phone number or an email so we can confirm.'; end if;
  if (select count(*) from __P__.mp_orders where created_at > now() - interval '10 minutes') > 20 then raise exception 'Lots of orders right now. Try again in a few minutes.'; end if;
  select * into pk from __P__.mp_packages where id = nullif(p->>'package_id', '')::uuid and active;
  v_days := coalesce(pk.days, 1);
  v_mpd := least(greatest(coalesce((i->>'meals_per_day')::int, 3), 1), 6);
  if jsonb_typeof(p->'meals') <> 'array' or jsonb_array_length(p->'meals') = 0 then raise exception 'Choose your meals first.'; end if;
  if jsonb_array_length(p->'meals') > 200 then raise exception 'That is too many meals for one order. Message us.'; end if;
  -- price every meal again from the components
  for m in select * from jsonb_array_elements(p->'meals') loop
    t := __Q__.mp_totals(m->'parts');
    if not coalesce((t->>'available')::boolean, false) or jsonb_array_length(coalesce(m->'parts', '[]'::jsonb)) = 0 then raise exception 'Something in your plan is no longer on the menu. Refresh the page.'; end if;
    if exists (select 1 from jsonb_array_elements(m->'parts') e where coalesce((e->>'x')::numeric, 1) not between 0.25 and 3) then raise exception 'A portion size is not allowed.'; end if;
    meals := meals || jsonb_build_array(jsonb_build_object('day', coalesce((m->>'day')::int, 1), 'slot', coalesce((m->>'slot')::int, 1),
      'name', left(coalesce(nullif(btrim(m->>'name'), ''), 'Meal'), 80), 'parts', m->'parts') || (t - 'available'));
  end loop;
  -- meals given for fewer days than the package repeat over the package
  sub := round((select sum((x->>'price')::numeric) from jsonb_array_elements(meals) x)
       * greatest(1, v_days::numeric / greatest(1, (select count(distinct x->>'day') from jsonb_array_elements(meals) x))));
  for a in select * from jsonb_array_elements(case when jsonb_typeof(p->'addons') = 'array' then p->'addons' else '[]'::jsonb end) loop
    select * into c from __P__.mp_components where id = (a->>'c')::uuid and active;
    if c.id is not null then addons := addons + c.price_thb * least(greatest(coalesce((a->>'qty')::int, 1), 1), 5) * v_days; end if;
  end loop;
  sub := sub + addons;
  disc := round(sub * coalesce(pk.discount, 0));
  select x into z from jsonb_array_elements(coalesce(__Q__.mp_settings()->'zones', '[]'::jsonb)) x where x->>'name' = p->>'zone' limit 1;
  v_fee := case when z is null then null when z->>'fee' is null then null else (z->>'fee')::numeric * v_days end;
  -- safety: never an automatic plan for these
  if coalesce((i->>'age')::int, 99) < 18 then reasons := reasons || 'Under 18'::text; end if;
  if coalesce((i->>'pregnant')::boolean, false) then reasons := reasons || 'Pregnant or breastfeeding'::text; end if;
  if nullif(btrim(coalesce(i->>'medical', '')), '') is not null then reasons := reasons || ('Medical: ' || left(i->>'medical', 120)); end if;
  if coalesce((i->>'below_floor')::boolean, false) then reasons := reasons || 'Calories would be below the safe minimum'::text; end if;
  if v_email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    select id into v_cust from __P__.customers where lower(email) = v_email and not coalesce(is_agency, false) order by created_at limit 1; end if;
  insert into __P__.mp_orders (status, customer_id, name, email, phone, intake, kind, program, package_id, days, meals_per_day, start_on, zone, address, window_text,
      meals, addons, meals_thb, discount_thb, delivery_thb, total_thb, review_reason, note)
    values (case when array_length(reasons, 1) > 0 then 'review' else 'new' end, v_cust, v_name, nullif(v_email, ''), v_phone, i,
      case when p->>'kind' in ('plan','set','custom','mixed') then p->>'kind' else 'plan' end, nullif(p->>'program', ''), pk.id, v_days, v_mpd,
      case when (p->>'start_on') ~ '^\d{4}-\d{2}-\d{2}$' then (p->>'start_on')::date end, nullif(left(p->>'zone', 60), ''), nullif(left(p->>'address', 300), ''),
      nullif(left(p->>'window', 60), ''), meals, coalesce(p->'addons', '[]'::jsonb), sub, disc, v_fee, sub - disc + coalesce(v_fee, 0),
      nullif(array_to_string(reasons, '. '), ''), nullif(left(btrim(coalesce(p->>'note', '')), 500), ''))
    returning * into o;
  insert into __P__.notices (kind, customer_id, ref_id, title, detail)
    values ('shop', v_cust, o.id, 'Meal plan order #' || o.number || ', ' || v_name || case when o.status = 'review' then ' (to review)' else '' end,
      coalesce(pk.name, v_days || ' days') || ', ' || v_mpd || ' meals a day. ' || to_char(o.total_thb, 'FM999,999,990') || ' THB. ' ||
      coalesce(o.review_reason || '. ', '') || 'Confirm it in Meal plans, Orders.');
  return jsonb_build_object('id', o.id, 'number', o.number, 'status', o.status, 'meals', sub, 'discount', disc, 'delivery', v_fee, 'total', o.total_thb);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200702, 11, 'patch', 'meal_requests:1200702', $TPL$revoke all on function __P__.mp_request(jsonb) from public;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200703, 11, 'patch', 'meal_requests:1200703', $TPL$grant execute on function __P__.mp_request(jsonb) to anon, authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'meal_requests:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
