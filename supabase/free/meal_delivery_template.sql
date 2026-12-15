insert into mf.template (ord, phase, kind, name, sql) values (308201, 3, 'patch', 'meal_delivery:308201', $TPL$create table if not exists __P__.mp_components (
  id uuid primary key default gen_random_uuid(),
  category text not null check (category in ('protein','carb','veg','dressing','snack')),
  name text not null,
  portion_g numeric not null default 0,
  kcal numeric not null default 0,
  protein_g numeric not null default 0,
  carbs_g numeric not null default 0,
  fat_g numeric not null default 0,
  price_thb numeric not null default 0,
  cost_thb numeric,
  tags text[] not null default '{}',
  allergens text[] not null default '{}',
  programs text[] not null default '{}',
  description text,
  notes text,
  image_url text,
  active boolean not null default true,
  sort int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1007101, 10, 'patch', 'meal_delivery:1007101', $TPL$create unique index if not exists mp_components_name on __P__.mp_components (lower(name));$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (308202, 3, 'patch', 'meal_delivery:308202', $TPL$create table if not exists __P__.mp_programs (
  key text primary key,
  name text not null,
  kcal_adj numeric not null default 0,
  protein_per_kg numeric not null default 1.6,
  any_component boolean not null default false,
  description text,
  notes text,
  active boolean not null default true,
  sort int not null default 0
);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (308203, 3, 'patch', 'meal_delivery:308203', $TPL$create table if not exists __P__.mp_set_meals (
  id uuid primary key default gen_random_uuid(),
  code text,
  name text not null,
  program text references __P__.mp_programs (key) on update cascade on delete set null,
  parts jsonb not null default '[]'::jsonb,
  description text,
  image_url text,
  active boolean not null default true,
  sort int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (308204, 3, 'patch', 'meal_delivery:308204', $TPL$create table if not exists __P__.mp_packages (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  days int not null check (days between 1 and 90),
  discount numeric not null default 0 check (discount >= 0 and discount < 1),
  active boolean not null default true,
  sort int not null default 0
);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408401, 4, 'patch', 'meal_delivery:408401', $TPL$create or replace function __Q__.mp_staff() returns boolean language sql stable security definer set search_path = '' as $f$
  select coalesce(__Q__.staff_role() in ('manager','admin','front_desk','resort','kitchen'), false)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (308205, 3, 'patch', 'meal_delivery:308205', $TPL$alter table __P__.mp_components enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (308206, 3, 'patch', 'meal_delivery:308206', $TPL$alter table __P__.mp_programs enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (308207, 3, 'patch', 'meal_delivery:308207', $TPL$alter table __P__.mp_set_meals enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (308208, 3, 'patch', 'meal_delivery:308208', $TPL$alter table __P__.mp_packages enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1007102, 10, 'patch', 'meal_delivery:1007102', $TPL$do $$ begin
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'mp_components' and policyname = 'mp_components_rw') then
    create policy mp_components_rw on __P__.mp_components for all to authenticated using (__Q__.mp_staff()) with check (__Q__.mp_staff()); end if;
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'mp_programs' and policyname = 'mp_programs_rw') then
    create policy mp_programs_rw on __P__.mp_programs for all to authenticated using (__Q__.mp_staff()) with check (__Q__.mp_staff()); end if;
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'mp_set_meals' and policyname = 'mp_set_meals_rw') then
    create policy mp_set_meals_rw on __P__.mp_set_meals for all to authenticated using (__Q__.mp_staff()) with check (__Q__.mp_staff()); end if;
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'mp_packages' and policyname = 'mp_packages_rw') then
    create policy mp_packages_rw on __P__.mp_packages for all to authenticated using (__Q__.mp_staff()) with check (__Q__.mp_staff()); end if;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200601, 11, 'patch', 'meal_delivery:1200601', $TPL$grant select, insert, update, delete on __P__.mp_components, __P__.mp_programs, __P__.mp_set_meals, __P__.mp_packages to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408402, 4, 'patch', 'meal_delivery:408402', $TPL$create or replace function __Q__.mp_settings() returns jsonb language sql stable security definer set search_path = '' as $f$
  select jsonb_build_object(
    'cutoff', '18:00', 'round_to', 5, 'floor_female', 1300, 'floor_male', 1500, 'tolerance', 0.10,
    'multipliers', '[0.5, 1, 1.5, 2]'::jsonb,
    'activity', '[{"name":"Desk job","factor":1.2},{"name":"Light (1-2x week)","factor":1.375},{"name":"Training 3-5x week","factor":1.55},{"name":"Daily training or fighter","factor":1.725}]'::jsonb,
    'variety', '{"same_protein_per_day":1,"repeat_meal_days":3,"proteins_per_week":3}'::jsonb,
    'allergens', '["Dairy","Egg","Fish","Shellfish","Peanut","Tree nuts","Soy","Gluten","Sesame"]'::jsonb,
    'zones', '[]'::jsonb, 'windows', '[]'::jsonb, 'delivery_note', '')
  || coalesce((select case when a.value ~ '^\s*\{' then a.value::jsonb end from __P__.app_settings a where a.key = 'meal_delivery'), '{}'::jsonb)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408403, 4, 'patch', 'meal_delivery:408403', $TPL$create or replace function __Q__.mp_totals(p_parts jsonb) returns jsonb language sql stable security definer set search_path = '' as $f$
  with p as (
    select c.*, greatest(coalesce((e->>'x')::numeric, 1), 0) x
    from jsonb_array_elements(case when jsonb_typeof(p_parts) = 'array' then p_parts else '[]'::jsonb end) e
    join __P__.mp_components c on c.id = (e->>'c')::uuid
  ), r as (select coalesce(nullif((__Q__.mp_settings()->>'round_to')::numeric, 0), 1) n)
  select jsonb_build_object(
    'kcal', round(coalesce(sum(p.kcal * p.x), 0)), 'protein', round(coalesce(sum(p.protein_g * p.x), 0)),
    'carbs', round(coalesce(sum(p.carbs_g * p.x), 0)), 'fat', round(coalesce(sum(p.fat_g * p.x), 0)),
    'grams', round(coalesce(sum(p.portion_g * p.x), 0)),
    'price', ceil(coalesce(sum(p.price_thb * p.x), 0) / (select n from r)) * (select n from r),
    'cost', case when bool_and(p.cost_thb is not null) then round(sum(p.cost_thb * p.x)) end,
    'allergens', coalesce((select jsonb_agg(distinct a order by a) from p, unnest(p.allergens) a), '[]'::jsonb),
    'available', count(*) = jsonb_array_length(case when jsonb_typeof(p_parts) = 'array' then p_parts else '[]'::jsonb end) and coalesce(bool_and(p.active), false))
  from p
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408404, 4, 'patch', 'meal_delivery:408404', $TPL$create or replace function __P__.mp_catalog() returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare s jsonb;
begin
  if not __Q__.feature('meal_delivery', false) then return jsonb_build_object('off', true); end if;
  s := __Q__.mp_settings();
  return jsonb_build_object(
    'settings', s - 'notes',
    'components', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'category', c.category, 'name', c.name, 'grams', c.portion_g, 'kcal', c.kcal,
        'protein', c.protein_g, 'carbs', c.carbs_g, 'fat', c.fat_g, 'price', c.price_thb, 'tags', c.tags, 'allergens', c.allergens, 'programs', c.programs,
        'description', c.description, 'image', c.image_url) order by c.category, c.sort, c.name)
      from __P__.mp_components c where c.active), '[]'::jsonb),
    'programs', coalesce((select jsonb_agg(jsonb_build_object('key', p.key, 'name', p.name, 'kcal_adj', p.kcal_adj, 'protein_per_kg', p.protein_per_kg,
        'any', p.any_component, 'description', p.description) order by p.sort, p.name) from __P__.mp_programs p where p.active), '[]'::jsonb),
    'meals', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'code', m.code, 'name', m.name, 'program', m.program, 'parts', m.parts,
        'description', m.description, 'image', m.image_url) || (__Q__.mp_totals(m.parts) - 'cost') order by m.sort, m.code, m.name)
      from __P__.mp_set_meals m where m.active and (__Q__.mp_totals(m.parts)->>'available')::boolean), '[]'::jsonb),
    'packages', coalesce((select jsonb_agg(jsonb_build_object('id', k.id, 'name', k.name, 'days', k.days, 'discount', k.discount) order by k.sort, k.days)
      from __P__.mp_packages k where k.active), '[]'::jsonb));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200602, 11, 'patch', 'meal_delivery:1200602', $TPL$revoke all on function __P__.mp_catalog() from public;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200603, 11, 'patch', 'meal_delivery:1200603', $TPL$grant execute on function __P__.mp_catalog() to anon, authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'meal_delivery:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
