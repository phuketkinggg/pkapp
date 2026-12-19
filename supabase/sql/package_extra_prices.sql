-- Extras at a special price with one package: for example a 400 class with a technique session added for 100 instead of its own 300.
-- packages.extra_prices maps an extra's id to its price when added to this package. Empty: the extra's own price.
alter table public.packages add column if not exists extra_prices jsonb not null default '{}'::jsonb;
grant select (extra_prices) on public.packages to anon, authenticated;

-- the price of an extra when added to a package
create or replace function private.addon_price(p_pkg uuid, p_extra uuid) returns numeric
language sql stable security definer set search_path to '' as $$
  select coalesce((select case when (k.extra_prices->>p_extra::text) ~ '^\d+(\.\d+)?$' then (k.extra_prices->>p_extra::text)::numeric end from public.packages k where k.id = p_pkg),
                  (select e.price_thb from public.packages e where e.id = p_extra))
$$;
revoke all on function private.addon_price(uuid, uuid) from public, anon, authenticated;

-- website list and the order check both use the special price (patched in place, skipped where older)
do $p$
declare f text; g text;
begin
  if to_regprocedure('public.package_addons(uuid)') is not null then
    f := pg_get_functiondef('public.package_addons(uuid)'::regprocedure);
    if position('addon_price' in f) = 0 then
      g := replace(f, '''price'', k.price_thb,', '''price'', private.addon_price(p_package, k.id), ''was'', case when private.addon_price(p_package, k.id) < k.price_thb then k.price_thb end,');
      if g = f then raise notice 'package_addons is an older version, special prices skipped'; else execute g; end if;
    end if;
  end if;
  if to_regprocedure('private.web_addons(jsonb,uuid)') is not null then
    f := pg_get_functiondef('private.web_addons(jsonb,uuid)'::regprocedure);
    if position('addon_price' in f) = 0 then
      g := replace(f, '''price'', k.price_thb * q,', '''price'', private.addon_price(p_pkg, k.id) * q,');
      if g = f then raise notice 'web_addons is an older version, special prices skipped'; else execute g;
        if position('addon_price' in pg_get_functiondef('private.web_addons(jsonb,uuid)'::regprocedure)) = 0 then raise exception 'web_addons special price patch did not apply'; end if; end if;
    end if;
  end if;
end $p$;
