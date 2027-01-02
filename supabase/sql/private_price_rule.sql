-- The private price rule (feature private_group_price): prices for any number of people and coaches from one rule.
-- app_settings key private_prices: {"per":{"2":1400,"3":1800,"4":2200,"5":2600},"max":5,"coaches":3}
--   per: what one coach costs for that many people, 1 hour. One person uses the normal private price (booking source Direct).
--   skip: package ids the fill leaves alone (for example a head coach's own private).
--   max: the most people one coach takes. More people need more coaches. coaches: the most coaches on one private.
-- The people are shared between the coaches as evenly as possible and each coach's price is added up:
-- 5 people with 2 coaches = 3 + 2 = 1800 + 1400 = 3200. Longer privates are pro rata (1.5 hours = 1.5 times).
alter table public.privates add column if not exists people int not null default 1;

create or replace function private.private_price(p_one int, p_people int, p_coaches int, p_minutes int default 60) returns int
language plpgsql stable security definer set search_path to '' as $f$
declare cfg jsonb; n int := greatest(coalesce(p_people, 1), 1); k int := greatest(coalesce(p_coaches, 1), 1); base int; extra int; tot numeric := 0; i int; each int; pr numeric; mx int;
begin
  begin cfg := (select value::jsonb from public.app_settings where key = 'private_prices'); exception when others then cfg := null; end;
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
end $f$;
revoke execute on function private.private_price(int, int, int, int) from public, anon;

-- what a private costs: for the app and the website. One person: the Direct price for the caller's price group.
create or replace function public.private_quote(p_people int, p_coaches int default 1, p_minutes int default 60) returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare v_one int; cfg jsonb; g text;
begin
  select price_group into g from public.customers where id = private.customer_id();
  select private.addon_for(b.price_thb, b.price_local_thb, coalesce(g, 'standard')) into v_one from public.booking_sources b where lower(b.name) = 'direct' order by b.name limit 1;
  begin cfg := (select value::jsonb from public.app_settings where key = 'private_prices'); exception when others then cfg := null; end;
  return jsonb_build_object('price', private.private_price(v_one, p_people, p_coaches, p_minutes), 'one', v_one,
    'max', coalesce(cfg -> 'max', 'null'::jsonb), 'per', coalesce(cfg -> 'per', '{}'::jsonb), 'on', private.feature('private_group_price', true));
end $f$;
grant execute on function public.private_quote(int, int, int) to anon, authenticated;


-- fill every private package's people and coaches prices from the rule (manager). Prices typed by hand stay;
-- the ones worked out by the rule are marked auto and worked out again every time.
-- Packs keep their discount: a 5 pack at 800 a session costs 800 / 900 of the rule price for each group.
create or replace function public.private_prices_fill() returns int
language plpgsql security definer set search_path to '' as $f$
declare cfg jsonb; v_one int; k record; mx int; mc int; np int; nc int; unit numeric; rule int; g jsonb; n int := 0; have jsonb;
begin
  if coalesce(private.staff_role(), '') <> 'manager' then raise exception 'Only a manager can change prices.'; end if;
  begin cfg := (select value::jsonb from public.app_settings where key = 'private_prices'); exception when others then cfg := null; end;
  if cfg is null then raise exception 'Set the private prices first.'; end if;
  mx := coalesce(nullif(cfg ->> 'max', '')::int, 5); mc := least(coalesce(nullif(cfg ->> 'coaches', '')::int, 3), 10);
  select b.price_thb into v_one from public.booking_sources b where lower(b.name) = 'direct' order by b.name limit 1;
  if v_one is null then raise exception 'Set the price of one private first (Settings, Booking sources, Direct).'; end if;
  for k in select * from public.packages where 'Privates' = any (covers) and coalesce(active, true) and not (coalesce(cfg -> 'skip', '[]'::jsonb) ? id::text) loop
    unit := coalesce(private.tier_unit(k.tiers, 1)::numeric, k.price_thb::numeric / greatest(coalesce(k.visit_limit, 1), 1));
    if unit is null or unit <= 0 then continue; end if;
    select coalesce(jsonb_agg(x), '[]'::jsonb) into g from jsonb_array_elements(coalesce(k.group_prices, '[]'::jsonb)) x where not coalesce((x ->> 'auto')::boolean, false);
    have := g;
    for nc in 1..mc loop
      for np in nc..least(mx * nc, 20) loop
        if np = 1 and nc = 1 then continue; end if;
        if exists (select 1 from jsonb_array_elements(have) x where (x ->> 'people')::int = np and (x ->> 'coaches')::int = nc) then continue; end if;
        rule := private.private_price(v_one, np, nc, 60);
        if rule is null then continue; end if;
        g := g || jsonb_build_array(jsonb_build_object('people', np, 'coaches', nc, 'price', (round(rule * unit / v_one / 10.0) * 10)::int, 'auto', true));
      end loop;
    end loop;
    select coalesce(jsonb_agg(x order by (x ->> 'people')::int, (x ->> 'coaches')::int), '[]'::jsonb) into g from jsonb_array_elements(g) x;
    if g is distinct from coalesce(k.group_prices, '[]'::jsonb) then update public.packages set group_prices = nullif(g, '[]'::jsonb) where id = k.id; n := n + 1; end if;
  end loop;
  return n;
end $f$;
revoke execute on function public.private_prices_fill() from public, anon;
grant execute on function public.private_prices_fill() to authenticated;

-- a customer says how many people are coming to a private they booked in the app (one coach)
create or replace function public.customer_private_people(p_private uuid, p_people int) returns int
language plpgsql security definer set search_path to '' as $f$
declare c public.customers; pr public.privates; v_one int; v_price int; n int := greatest(coalesce(p_people, 1), 1);
begin
  select * into c from public.customers where id = private.customer_id();
  if c.id is null then raise exception 'Sign in first.'; end if;
  select * into pr from public.privates where id = p_private and customer_id = c.id;
  if pr.id is null then raise exception 'That private was not found.'; end if;
  if pr.status not in ('requested', 'confirmed') or (pr.paid and pr.purchase_id is null) then raise exception 'This private cannot be changed now. Ask at the front desk.'; end if;
  if n = coalesce(pr.people, 1) then return pr.price_thb; end if;
  select private.addon_for(b.price_thb, b.price_local_thb, c.price_group) into v_one from public.booking_sources b where lower(b.name) = 'direct' order by b.name limit 1;
  v_price := private.private_price(v_one, n, 1, coalesce(pr.minutes, 60));
  if n > 1 and v_price is null then raise exception 'For that many people, message us and we will set it up.'; end if;
  update public.privates set people = n, price_thb = case when purchase_id is null then coalesce(v_price, price_thb) else price_thb end where id = pr.id;
  return coalesce(v_price, pr.price_thb);
end $f$;
grant execute on function public.customer_private_people(uuid, int) to authenticated;

-- paying for a private with several people: the room charge and the price use the group price
do $p$ declare d text; begin
  d := pg_get_functiondef('public.customer_private_pay(uuid,text)'::regprocedure);
  if position('private.private_price(' in d) = 0 then
    d := replace(d, 'if v_price is null then raise exception ''Ask at the front desk.''; end if;',
      'if v_price is null then raise exception ''Ask at the front desk.''; end if;
  if coalesce(pr.people, 1) > 1 then v_price := coalesce(private.private_price(v_price, pr.people, 1, coalesce(pr.minutes, 60)), v_price); end if;');
    if position('private.private_price(' in d) > 0 then execute d; else raise notice 'customer_private_pay: older version, skipped'; end if;
  end if;
end $p$;

-- the AI books groups with the same prices (ai_booking_auto): people on one coach
do $p$ declare d text; begin
  if to_regprocedure('public.ai_booking_auto(uuid)') is null then return; end if;
  d := pg_get_functiondef('public.ai_booking_auto(uuid)'::regprocedure);
  if position('private.private_price(' in d) = 0 then
    d := replace(d, 'elsif coalesce(b.people, 1) > 1 and (cfg -> ''prices'' ->> b.people::text) ~ ''^\d+$'' then v_price := (cfg -> ''prices'' ->> b.people::text)::int;',
      'elsif coalesce(b.people, 1) > 1 and private.private_price((select private.addon_for(bs.price_thb, bs.price_local_thb, cu.price_group) from public.booking_sources bs where bs.id = v_source), b.people, 1, b.minutes) is not null then
    v_price := private.private_price((select private.addon_for(bs.price_thb, bs.price_local_thb, cu.price_group) from public.booking_sources bs where bs.id = v_source), b.people, 1, b.minutes);
  elsif coalesce(b.people, 1) > 1 and (cfg -> ''prices'' ->> b.people::text) ~ ''^\d+$'' then v_price := (cfg -> ''prices'' ->> b.people::text)::int;');
    d := replace(d, 'insert into public.privates (customer_id, coach_id, date, start_time, minutes, source_id, purchase_id, price_thb, coach_pct, status, paid, notes)',
      'insert into public.privates (people, customer_id, coach_id, date, start_time, minutes, source_id, purchase_id, price_thb, coach_pct, status, paid, notes)');
    d := replace(d, 'values (cu.id, v_coach, b.date,', 'values (greatest(coalesce(b.people, 1), 1), cu.id, v_coach, b.date,');
    if position('private.private_price(' in d) > 0 and position('values (greatest(coalesce(b.people' in d) > 0 then execute d; else raise notice 'ai_booking_auto: older version, skipped'; end if;
  end if;
end $p$;
notify pgrst, 'reload schema';
