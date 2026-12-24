-- Fitness Zone as an extra when buying a package online or in the app (feature web_fz_addon, on by default).
-- A package with a Fitness Zone add-on price (addon_fz_thb) that does not already cover the Fitness Zone offers the matching
-- Fitness Zone package as an extra, at the add-on price: 1 time for single sessions and day passes, the same number of visits
-- for visit packs, and the closest length for weeks, months and longer.
create or replace function private.fz_match(p_pkg uuid)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare k public.packages; r uuid;
begin
  select * into k from public.packages where id = p_pkg;
  if k.id is null or k.addon_fz_thb is null or 'Fitness zone' = any (coalesce(k.covers, '{}')) then return null; end if;
  if coalesce(k.visit_limit, 0) = 1 or k.duration_days = 1 then
    select e.id into r from public.packages e where e.active and e.covers @> array['Fitness zone'] and not e.covers @> array['Muay Thai'] and e.visit_limit = 1 and coalesce(e.audience,'all') = 'all' order by e.price_thb limit 1;
  elsif coalesce(k.visit_limit, 0) > 1 and coalesce(k.duration_days, 0) < 28 then
    select e.id into r from public.packages e where e.active and e.covers @> array['Fitness zone'] and not e.covers @> array['Muay Thai'] and e.visit_limit = k.visit_limit and coalesce(e.audience,'all') = 'all' order by e.price_thb limit 1;
  elsif k.duration_days is not null then
    select e.id into r from public.packages e where e.active and e.covers @> array['Fitness zone'] and not e.covers @> array['Muay Thai'] and e.visit_limit is null and e.duration_days is not null and coalesce(e.audience,'all') = 'all'
      order by abs(e.duration_days - k.duration_days), e.price_thb limit 1;
  end if;
  return r;
end $$;
revoke all on function private.fz_match(uuid) from public, anon, authenticated;

-- the extras of a package: the business's chosen extras, plus the matching Fitness Zone package
do $do$
declare d text;
begin
  if to_regprocedure('private.package_addon_ids_base(uuid)') is null then
    select pg_get_functiondef('private.package_addon_ids(uuid)'::regprocedure) into d;
    if d is null then raise notice 'package_addon_ids missing, skipped'; return; end if;
    execute replace(d, 'FUNCTION private.package_addon_ids(', 'FUNCTION private.package_addon_ids_base(');
  end if;
end $do$;
create or replace function private.package_addon_ids(p_pkg uuid)
returns uuid[] language plpgsql stable security definer set search_path = '' as $$
declare ids uuid[] := private.package_addon_ids_base(p_pkg); f uuid;
begin
  if private.feature('web_fz_addon', true) then
    f := private.fz_match(p_pkg);
    if f is not null and not (f = any (ids)) then ids := ids || f; end if;
  end if;
  return ids;
end $$;

-- its price: a price set on the package for that extra, else the Fitness Zone add-on price (never more than the Fitness Zone package itself), else the extra's own price
create or replace function private.addon_price(p_pkg uuid, p_extra uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select case when (k.extra_prices->>p_extra::text) ~ '^\d+(\.\d+)?$' then (k.extra_prices->>p_extra::text)::numeric end from public.packages k where k.id = p_pkg),
                  (select least(k.addon_fz_thb, e.price_thb)::numeric from public.packages k, public.packages e where k.id = p_pkg and e.id = p_extra and k.addon_fz_thb is not null and private.feature('web_fz_addon', true) and private.fz_match(p_pkg) = p_extra),
                  (select e.price_thb from public.packages e where e.id = p_extra))
$$;
