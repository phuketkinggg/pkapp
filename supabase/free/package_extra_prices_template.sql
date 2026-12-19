insert into mf.template (ord, phase, kind, name, sql) values (309902, 3, 'patch', 'package_extra_prices:309902', $TPL$alter table __P__.packages add column if not exists extra_prices jsonb not null default '{}'::jsonb;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201902, 11, 'patch', 'package_extra_prices:1201902', $TPL$grant select (extra_prices) on __P__.packages to anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409902, 4, 'patch', 'package_extra_prices:409902', $TPL$create or replace function __Q__.addon_price(p_pkg uuid, p_extra uuid) returns numeric
language sql stable security definer set search_path to '' as $$
  select coalesce((select case when (k.extra_prices->>p_extra::text) ~ '^\d+(\.\d+)?$' then (k.extra_prices->>p_extra::text)::numeric end from __P__.packages k where k.id = p_pkg),
                  (select e.price_thb from __P__.packages e where e.id = p_extra))
$$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201903, 11, 'patch', 'package_extra_prices:1201903', $TPL$revoke all on function __Q__.addon_price(uuid, uuid) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1008802, 10, 'patch', 'package_extra_prices:1008802', $TPL$do $p$
declare f text; g text;
begin
  if to_regprocedure('__P__.package_addons(uuid)') is not null then
    f := pg_get_functiondef('__P__.package_addons(uuid)'::regprocedure);
    if position('addon_price' in f) = 0 then
      g := replace(f, '''price'', k.price_thb,', '''price'', __Q__.addon_price(p_package, k.id), ''was'', case when __Q__.addon_price(p_package, k.id) < k.price_thb then k.price_thb end,');
      if g = f then raise notice 'package_addons is an older version, special prices skipped'; else execute g; end if;
    end if;
  end if;
  if to_regprocedure('__Q__.web_addons(jsonb,uuid)') is not null then
    f := pg_get_functiondef('__Q__.web_addons(jsonb,uuid)'::regprocedure);
    if position('addon_price' in f) = 0 then
      g := replace(f, '''price'', k.price_thb * q,', '''price'', __Q__.addon_price(p_pkg, k.id) * q,');
      if g = f then raise notice 'web_addons is an older version, special prices skipped'; else execute g;
        if position('addon_price' in pg_get_functiondef('__Q__.web_addons(jsonb,uuid)'::regprocedure)) = 0 then raise exception 'web_addons special price patch did not apply'; end if; end if;
    end if;
  end if;
end $p$;$TPL$);
