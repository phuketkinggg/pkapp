insert into mf.template (ord, phase, kind, name, sql) values (1202301, 11, 'patch', 'fz_addon:1202301', $TPL$create or replace function __Q__.fz_match(p_pkg uuid)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare k __P__.packages; r uuid;
begin
  select * into k from __P__.packages where id = p_pkg;
  if k.id is null or k.addon_fz_thb is null or 'Fitness zone' = any (coalesce(k.covers, '{}')) then return null; end if;
  if coalesce(k.visit_limit, 0) = 1 or k.duration_days = 1 then
    select e.id into r from __P__.packages e where e.active and e.covers @> array['Fitness zone'] and not e.covers @> array['Muay Thai'] and e.visit_limit = 1 and coalesce(e.audience,'all') = 'all' order by e.price_thb limit 1;
  elsif coalesce(k.visit_limit, 0) > 1 and coalesce(k.duration_days, 0) < 28 then
    select e.id into r from __P__.packages e where e.active and e.covers @> array['Fitness zone'] and not e.covers @> array['Muay Thai'] and e.visit_limit = k.visit_limit and coalesce(e.audience,'all') = 'all' order by e.price_thb limit 1;
  elsif k.duration_days is not null then
    select e.id into r from __P__.packages e where e.active and e.covers @> array['Fitness zone'] and not e.covers @> array['Muay Thai'] and e.visit_limit is null and e.duration_days is not null and coalesce(e.audience,'all') = 'all'
      order by abs(e.duration_days - k.duration_days), e.price_thb limit 1;
  end if;
  return r;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202302, 11, 'patch', 'fz_addon:1202302', $TPL$revoke all on function __Q__.fz_match(uuid) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202303, 11, 'patch', 'fz_addon:1202303', $TPL$do $do$
declare d text;
begin
  if to_regprocedure('__Q__.package_addon_ids_base(uuid)') is null then
    select pg_get_functiondef('__Q__.package_addon_ids(uuid)'::regprocedure) into d;
    if d is null then raise notice 'package_addon_ids missing, skipped'; return; end if;
    execute replace(d, 'FUNCTION __Q__.package_addon_ids(', 'FUNCTION __Q__.package_addon_ids_base(');
  end if;
end $do$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202304, 11, 'patch', 'fz_addon:1202304', $TPL$create or replace function __Q__.package_addon_ids(p_pkg uuid)
returns uuid[] language plpgsql stable security definer set search_path = '' as $$
declare ids uuid[] := __Q__.package_addon_ids_base(p_pkg); f uuid;
begin
  if __Q__.feature('web_fz_addon', true) then
    f := __Q__.fz_match(p_pkg);
    if f is not null and not (f = any (ids)) then ids := ids || f; end if;
  end if;
  return ids;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202305, 11, 'patch', 'fz_addon:1202305', $TPL$create or replace function __Q__.addon_price(p_pkg uuid, p_extra uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select coalesce((select case when (k.extra_prices->>p_extra::text) ~ '^\d+(\.\d+)?$' then (k.extra_prices->>p_extra::text)::numeric end from __P__.packages k where k.id = p_pkg),
                  (select least(k.addon_fz_thb, e.price_thb)::numeric from __P__.packages k, __P__.packages e where k.id = p_pkg and e.id = p_extra and k.addon_fz_thb is not null and __Q__.feature('web_fz_addon', true) and __Q__.fz_match(p_pkg) = p_extra),
                  (select e.price_thb from __P__.packages e where e.id = p_extra))
$$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'fz_addon:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
