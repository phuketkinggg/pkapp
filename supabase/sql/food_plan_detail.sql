-- Food plans say exactly what the guest has (feature food_plans): the add-on of a booking extra (protein shake made with milk)
-- or the other choice when it is not taken (made with water, set in Booking page extras), and for how many guests.
-- Stays get each food plan as its own line, with its days and kitchen note, so the desk sees it clearly.

-- the food plan name from what was bought: the extra's name, its add-on (or the other choice) and the number of guests
create or replace function private.food_plan_name(p_pkg text, e jsonb) returns text language plpgsql immutable set search_path to '' as $f$
declare nm text := coalesce(e->>'name', p_pkg); g text;
begin
  if jsonb_typeof(e->'addon') = 'object' and nullif(e->'addon'->>'name', '') is not null then
    if position(lower(', ' || (e->'addon'->>'name')) in lower(coalesce(p_pkg, ''))) > 0 then nm := nm || ', ' || (e->'addon'->>'name');
    elsif nullif(e->'addon'->>'off', '') is not null then nm := nm || ', ' || (e->'addon'->>'off'); end if;
  end if;
  g := substring(coalesce(p_pkg, '') from 'for (\d+) guests');
  if g is not null then nm := nm || ', for ' || g || ' guests'; end if;
  return left(nm, 80);
end $f$;

-- new food plans from a purchase use it
do $p$
declare s text; f regprocedure := to_regprocedure('private.food_plan_from_purchase()');
begin
  if f is null then raise notice 'no food_plan_from_purchase here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('food_plan_name' in s) > 0 then return; end if;
  if position('nm := e->>''name'';' in s) = 0 then raise notice 'food_plan_from_purchase is a different version, skipped'; return; end if;
  execute replace(s, 'nm := e->>''name'';', 'nm := private.food_plan_name(new.package_name, e);');
  if position('food_plan_name' in pg_get_functiondef(f)) = 0 then raise exception 'food_plan_from_purchase patch did not apply'; end if;
end $p$;

-- food plans already made from a purchase get the full name too (milk, water, guests)
do $b$
declare r record; e jsonb; ex jsonb;
begin
  if to_regclass('public.food_plans') is null then return; end if;
  ex := coalesce((select case when a.value ~ '^\s*\{' then a.value::jsonb->'extras' end from public.app_settings a where a.key = 'room_rates'), '[]'::jsonb);
  for r in select f.id, f.name, p.package_name from public.food_plans f join public.purchases p on p.id = f.purchase_id where not f.removed loop
    select x into e from jsonb_array_elements(ex) x where x->>'cat' = 'cafe' and position(lower(x->>'name') in lower(r.package_name)) = 1 limit 1;
    if e is not null and private.food_plan_name(r.package_name, e) is distinct from r.name then
      update public.food_plans set name = private.food_plan_name(r.package_name, e) where id = r.id;
    end if;
  end loop;
end $b$;

-- the food plans of each stay: one line each (name, meals a day, days, kitchen note), and all of them as one line
create or replace function public.food_plans_stays(p_ids uuid[]) returns jsonb language plpgsql stable security definer set search_path to '' as $f$
begin
  if coalesce(private.staff_role(),'') not in ('manager','admin','front_desk','resort','kitchen') then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('stay_id', s.id, 'plans', x.plans, 'items', x.items)) from public.stays s
    cross join lateral (select string_agg(distinct f.name || coalesce(', ' || f.per_day || ' a day', ''), '; ') plans,
        jsonb_agg(jsonb_build_object('name', f.name, 'per_day', f.per_day, 'from', f.starts_on, 'to', f.ends_on, 'note', f.note) order by f.starts_on, f.name) items
      from public.food_plans f where f.customer_id = s.customer_id and not f.removed
        and f.starts_on <= s.check_out and coalesce(f.ends_on, s.check_out) >= s.check_in) x
    where s.id = any(p_ids) and x.plans is not null), '[]'::jsonb);
end $f$;
revoke all on function public.food_plans_stays(uuid[]) from public, anon;
grant execute on function public.food_plans_stays(uuid[]) to authenticated;
notify pgrst, 'reload schema';
