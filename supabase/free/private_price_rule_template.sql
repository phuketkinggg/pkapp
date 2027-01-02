insert into mf.template (ord, phase, kind, name, sql) values (413001, 4, 'patch', 'private_price_rule:413001', $TPL$alter table __P__.privates add column if not exists people int not null default 1;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413002, 4, 'patch', 'private_price_rule:413002', $TPL$create or replace function __Q__.private_price(p_one int, p_people int, p_coaches int, p_minutes int default 60) returns int
language plpgsql stable security definer set search_path to '' as $f$
declare cfg jsonb; n int := greatest(coalesce(p_people, 1), 1); k int := greatest(coalesce(p_coaches, 1), 1); base int; extra int; tot numeric := 0; i int; each int; pr numeric; mx int;
begin
  begin cfg := (select value::jsonb from __P__.app_settings where key = 'private_prices'); exception when others then cfg := null; end;
  cfg := coalesce(cfg, '{}'::jsonb);
  mx := case when (cfg ->> 'max') ~ '^\d+$' then (cfg ->> 'max')::int else null end;
  base := n / k; extra := n % k;
  for i in 1..k loop
    each := base + case when i <= extra then 1 else 0 end;
    if mx is not null and each > mx then return null; end if;
    if each <= 1 then pr := p_one;
    elsif (cfg -> 'per' ->> each::text) ~ '^\d+$' then pr := (cfg -> 'per' ->> each::text)::int;
    else return null; end if;
    if pr is null then return null; end if;
    tot := tot + pr;
  end loop;
  return round(tot * greatest(coalesce(p_minutes, 60), 15) / 60.0)::int;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413003, 4, 'patch', 'private_price_rule:413003', $TPL$revoke execute on function __Q__.private_price(int, int, int, int) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413004, 4, 'patch', 'private_price_rule:413004', $TPL$create or replace function __P__.private_quote(p_people int, p_coaches int default 1, p_minutes int default 60) returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare v_one int; cfg jsonb; g text;
begin
  select price_group into g from __P__.customers where id = __Q__.customer_id();
  select __Q__.addon_for(b.price_thb, b.price_local_thb, coalesce(g, 'standard')) into v_one from __P__.booking_sources b where lower(b.name) = 'direct' order by b.name limit 1;
  begin cfg := (select value::jsonb from __P__.app_settings where key = 'private_prices'); exception when others then cfg := null; end;
  return jsonb_build_object('price', __Q__.private_price(v_one, p_people, p_coaches, p_minutes), 'one', v_one,
    'max', coalesce(cfg -> 'max', 'null'::jsonb), 'per', coalesce(cfg -> 'per', '{}'::jsonb), 'on', __Q__.feature('private_group_price', true));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413005, 4, 'patch', 'private_price_rule:413005', $TPL$grant execute on function __P__.private_quote(int, int, int) to anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413006, 4, 'patch', 'private_price_rule:413006', $TPL$create or replace function __P__.private_prices_fill() returns int
language plpgsql security definer set search_path to '' as $f$
declare cfg jsonb; v_one int; k record; mx int; mc int; np int; nc int; unit numeric; rule int; g jsonb; n int := 0; have jsonb;
begin
  if coalesce(__Q__.staff_role(), '') <> 'manager' then raise exception 'Only a manager can change prices.'; end if;
  begin cfg := (select value::jsonb from __P__.app_settings where key = 'private_prices'); exception when others then cfg := null; end;
  if cfg is null then raise exception 'Set the private prices first.'; end if;
  mx := coalesce(nullif(cfg ->> 'max', '')::int, 5); mc := least(coalesce(nullif(cfg ->> 'coaches', '')::int, 3), 10);
  select b.price_thb into v_one from __P__.booking_sources b where lower(b.name) = 'direct' order by b.name limit 1;
  if v_one is null then raise exception 'Set the price of one private first (Settings, Booking sources, Direct).'; end if;
  for k in select * from __P__.packages where 'Privates' = any (covers) and coalesce(active, true) and not (coalesce(cfg -> 'skip', '[]'::jsonb) ? id::text) loop
    unit := coalesce(__Q__.tier_unit(k.tiers, 1)::numeric, k.price_thb::numeric / greatest(coalesce(k.visit_limit, 1), 1));
    if unit is null or unit <= 0 then continue; end if;
    select coalesce(jsonb_agg(x), '[]'::jsonb) into g from jsonb_array_elements(coalesce(k.group_prices, '[]'::jsonb)) x where not coalesce((x ->> 'auto')::boolean, false);
    have := g;
    for nc in 1..mc loop
      for np in nc..least(mx * nc, 20) loop
        if np = 1 and nc = 1 then continue; end if;
        if exists (select 1 from jsonb_array_elements(have) x where (x ->> 'people')::int = np and (x ->> 'coaches')::int = nc) then continue; end if;
        rule := __Q__.private_price(v_one, np, nc, 60);
        if rule is null then continue; end if;
        g := g || jsonb_build_array(jsonb_build_object('people', np, 'coaches', nc, 'price', (round(rule * unit / v_one / 10.0) * 10)::int, 'auto', true));
      end loop;
    end loop;
    select coalesce(jsonb_agg(x order by (x ->> 'people')::int, (x ->> 'coaches')::int), '[]'::jsonb) into g from jsonb_array_elements(g) x;
    if g is distinct from coalesce(k.group_prices, '[]'::jsonb) then update __P__.packages set group_prices = nullif(g, '[]'::jsonb) where id = k.id; n := n + 1; end if;
  end loop;
  return n;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413007, 4, 'patch', 'private_price_rule:413007', $TPL$revoke execute on function __P__.private_prices_fill() from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413008, 4, 'patch', 'private_price_rule:413008', $TPL$grant execute on function __P__.private_prices_fill() to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413009, 4, 'patch', 'private_price_rule:413009', $TPL$create or replace function __P__.customer_private_people(p_private uuid, p_people int) returns int
language plpgsql security definer set search_path to '' as $f$
declare c __P__.customers; pr __P__.privates; v_one int; v_price int; n int := greatest(coalesce(p_people, 1), 1);
begin
  select * into c from __P__.customers where id = __Q__.customer_id();
  if c.id is null then raise exception 'Sign in first.'; end if;
  select * into pr from __P__.privates where id = p_private and customer_id = c.id;
  if pr.id is null then raise exception 'That private was not found.'; end if;
  if pr.status not in ('requested', 'confirmed') or (pr.paid and pr.purchase_id is null) then raise exception 'This private cannot be changed now. Ask at the front desk.'; end if;
  if n = coalesce(pr.people, 1) then return pr.price_thb; end if;
  select __Q__.addon_for(b.price_thb, b.price_local_thb, c.price_group) into v_one from __P__.booking_sources b where lower(b.name) = 'direct' order by b.name limit 1;
  v_price := __Q__.private_price(v_one, n, 1, coalesce(pr.minutes, 60));
  if n > 1 and v_price is null then raise exception 'For that many people, message us and we will set it up.'; end if;
  update __P__.privates set people = n, price_thb = case when purchase_id is null then coalesce(v_price, price_thb) else price_thb end where id = pr.id;
  return coalesce(v_price, pr.price_thb);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413010, 4, 'patch', 'private_price_rule:413010', $TPL$grant execute on function __P__.customer_private_people(uuid, int) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413011, 4, 'patch', 'private_price_rule:413011', $TPL$do $p$ declare d text; begin
  d := pg_get_functiondef('__P__.customer_private_pay(uuid,text)'::regprocedure);
  if position('__Q__.private_price(' in d) = 0 then
    d := replace(d, 'if v_price is null then raise exception ''Ask at the front desk.''; end if;',
      'if v_price is null then raise exception ''Ask at the front desk.''; end if;
  if coalesce(pr.people, 1) > 1 then v_price := coalesce(__Q__.private_price(v_price, pr.people, 1, coalesce(pr.minutes, 60)), v_price); end if;');
    if position('__Q__.private_price(' in d) > 0 then execute d; else raise notice 'customer_private_pay: older version, skipped'; end if;
  end if;
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413012, 4, 'patch', 'private_price_rule:413012', $TPL$do $p$ declare d text; begin
  if to_regprocedure('__P__.ai_booking_auto(uuid)') is null then return; end if;
  d := pg_get_functiondef('__P__.ai_booking_auto(uuid)'::regprocedure);
  if position('__Q__.private_price(' in d) = 0 then
    d := replace(d, 'elsif coalesce(b.people, 1) > 1 and (cfg -> ''prices'' ->> b.people::text) ~ ''^\d+$'' then v_price := (cfg -> ''prices'' ->> b.people::text)::int;',
      'elsif coalesce(b.people, 1) > 1 and __Q__.private_price((select __Q__.addon_for(bs.price_thb, bs.price_local_thb, cu.price_group) from __P__.booking_sources bs where bs.id = v_source), b.people, 1, b.minutes) is not null then
    v_price := __Q__.private_price((select __Q__.addon_for(bs.price_thb, bs.price_local_thb, cu.price_group) from __P__.booking_sources bs where bs.id = v_source), b.people, 1, b.minutes);
  elsif coalesce(b.people, 1) > 1 and (cfg -> ''prices'' ->> b.people::text) ~ ''^\d+$'' then v_price := (cfg -> ''prices'' ->> b.people::text)::int;');
    d := replace(d, 'insert into __P__.privates (customer_id, coach_id, date, start_time, minutes, source_id, purchase_id, price_thb, coach_pct, status, paid, notes)',
      'insert into __P__.privates (people, customer_id, coach_id, date, start_time, minutes, source_id, purchase_id, price_thb, coach_pct, status, paid, notes)');
    d := replace(d, 'values (cu.id, v_coach, b.date,', 'values (greatest(coalesce(b.people, 1), 1), cu.id, v_coach, b.date,');
    if position('__Q__.private_price(' in d) > 0 and position('values (greatest(coalesce(b.people' in d) > 0 then execute d; else raise notice 'ai_booking_auto: older version, skipped'; end if;
  end if;
end $p$;$TPL$);
