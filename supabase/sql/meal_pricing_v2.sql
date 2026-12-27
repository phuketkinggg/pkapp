-- Meal plan pricing, new model (Dec 2026): every plan meal = base charge + each item at the add-on rate x its portion,
-- rounded up to round_to (5 baht). Extras and drinks alone = the item at the add-on rate, rounded up.
-- Settings in app_settings meal_delivery: base_charge (default 0), addon_rate (default 1). With the defaults the price is
-- the same as before (the sum of the items), so this changes nothing until a business sets them (Pangea: 80 and 0.7).
-- Patches check that they applied and skip where a database has no meal plans or another version.

do $$ declare d text; begin
  if to_regprocedure('private.mp_settings()') is null then raise notice 'no meal plans here, skipped'; return; end if;
  select pg_get_functiondef('private.mp_settings()'::regprocedure) into d;
  if position('base_charge' in d) = 0 then
    d := replace(d, '''round_to'', 5,', '''round_to'', 5, ''base_charge'', 0, ''addon_rate'', 1,');
    if position('base_charge' in d) = 0 then raise notice 'mp_settings is another version here, skipped'; else execute d; end if;
  end if;

  select pg_get_functiondef('private.mp_totals(jsonb)'::regprocedure) into d;
  if position('addon_rate' in d) = 0 then
    d := replace(d, '''price'', ceil(coalesce(sum(p.price_thb * p.x), 0) / (select n from r)) * (select n from r),',
      '''price'', case when count(*) = 0 then 0 else ceil((coalesce((private.mp_settings()->>''base_charge'')::numeric, 0)
        + coalesce(sum(p.price_thb * p.x), 0) * coalesce(nullif((private.mp_settings()->>''addon_rate'')::numeric, 0), 1)) / (select n from r) - 0.000001) * (select n from r) end,');
    if position('addon_rate' in d) = 0 then raise notice 'mp_totals is another version here, skipped'; else execute d; end if;
  end if;

  select pg_get_functiondef('public.mp_request(jsonb)'::regprocedure) into d;
  if position('addon_rate' in d) = 0 then
    d := replace(d, 'addons := addons + c.price_thb * least(',
      'addons := addons + (ceil(c.price_thb * coalesce(nullif((private.mp_settings()->>''addon_rate'')::numeric, 0), 1) / 5 - 0.000001) * 5) * least(');
    if position('addon_rate' in d) = 0 then raise notice 'mp_request is another version here, skipped'; else execute d; end if;
  end if;
end $$;
