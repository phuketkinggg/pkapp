insert into mf.template (ord, phase, kind, name, sql) values (1010001, 10, 'patch', 'meal_pricing_v2:1010001', $TPL$do $$ declare d text; begin
  if to_regprocedure('__Q__.mp_settings()') is null then raise notice 'no meal plans here, skipped'; return; end if;
  select pg_get_functiondef('__Q__.mp_settings()'::regprocedure) into d;
  if position('base_charge' in d) = 0 then
    d := replace(d, '''round_to'', 5,', '''round_to'', 5, ''base_charge'', 0, ''addon_rate'', 1,');
    if position('base_charge' in d) = 0 then raise notice 'mp_settings is another version here, skipped'; else execute d; end if;
  end if;

  select pg_get_functiondef('__Q__.mp_totals(jsonb)'::regprocedure) into d;
  if position('addon_rate' in d) = 0 then
    d := replace(d, '''price'', ceil(coalesce(sum(p.price_thb * p.x), 0) / (select n from r)) * (select n from r),',
      '''price'', case when count(*) = 0 then 0 else ceil((coalesce((__Q__.mp_settings()->>''base_charge'')::numeric, 0)
        + coalesce(sum(p.price_thb * p.x), 0) * coalesce(nullif((__Q__.mp_settings()->>''addon_rate'')::numeric, 0), 1)) / (select n from r) - 0.000001) * (select n from r) end,');
    if position('addon_rate' in d) = 0 then raise notice 'mp_totals is another version here, skipped'; else execute d; end if;
  end if;

  select pg_get_functiondef('__P__.mp_request(jsonb)'::regprocedure) into d;
  if position('addon_rate' in d) = 0 then
    d := replace(d, 'addons := addons + c.price_thb * least(',
      'addons := addons + (ceil(c.price_thb * coalesce(nullif((__Q__.mp_settings()->>''addon_rate'')::numeric, 0), 1) / 5 - 0.000001) * 5) * least(');
    if position('addon_rate' in d) = 0 then raise notice 'mp_request is another version here, skipped'; else execute d; end if;
  end if;
end $$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'meal_pricing_v2:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
