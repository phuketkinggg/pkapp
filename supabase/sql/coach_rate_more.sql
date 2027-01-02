-- Coach own rates, more (feature coach_rates):
--   private_pack_rate_thb: what a session with this coach costs on a pack of 2 or more (for example 800: a 10 pack is 8,000).
--     Empty: the coach's own rate. The customer pays the difference from the pack session as a top up.
--   private_min_share_thb: the least this coach is paid for one private (for example 400). Below that the private pays them this.
--   privates.own_rate: false when the coach is filling in and nobody asked for them: the normal price, no own rate.
--     Empty: the own rate applies, as before.
alter table public.staff add column if not exists private_pack_rate_thb int;
alter table public.staff add column if not exists private_min_share_thb int;
grant select (private_pack_rate_thb, private_min_share_thb) on public.staff to authenticated;
alter table public.privates add column if not exists own_rate boolean;

-- the coach's price for this private: on a pack of 2 or more sessions their pack rate, else their own rate
create or replace function private.coach_rate_for(p_coach uuid, p_purchase uuid) returns int
language sql stable security definer set search_path to '' as $f$
  select case when p_purchase is not null and coalesce((select visit_limit from public.purchases where id = p_purchase), 1) > 1
    then coalesce(s.private_pack_rate_thb, s.private_rate_thb) else s.private_rate_thb end
  from public.staff s where s.id = p_coach
$f$;

create or replace function private.private_rate_trg() returns trigger
language plpgsql security definer set search_path to '' as $f$
declare rate int; direct boolean; ms int; calc int;
begin
  if new.lead_id is not null then new.price_thb := 0; new.extra_thb := 0; new.extra_paid := false; new.extra_method := null; return new; end if;
  if new.status = 'cancelled' then return new; end if;
  if tg_op = 'UPDATE' and new.extra_paid and old.extra_paid then return new; end if;  -- a paid top up never changes
  if tg_op = 'UPDATE' and old.coach_id is not distinct from new.coach_id and old.preferred_coach_id is not distinct from new.preferred_coach_id
     and old.purchase_id is not distinct from new.purchase_id and old.price_thb is not distinct from new.price_thb
     and old.own_rate is not distinct from new.own_rate then return new; end if;
  -- filling in (own_rate false): the normal price
  rate := case when new.own_rate is false then null else private.coach_rate_for(coalesce(new.coach_id, new.preferred_coach_id), new.purchase_id) end;
  if new.purchase_id is not null then
    new.extra_thb := case when rate is not null then greatest(rate - coalesce(new.price_thb, 0), 0) else 0 end;
    if new.extra_thb = 0 then new.extra_paid := false; new.extra_method := null; end if;
  else
    new.extra_thb := 0; new.extra_paid := false; new.extra_method := null;
    -- paid direct (no agency): the coach's own price
    direct := new.source_id is null or exists (select 1 from public.booking_sources b where b.id = new.source_id and lower(b.name) = 'direct');
    if rate is not null and direct and not coalesce(new.paid, false) and coalesce(new.fee_thb, 0) = 0 and coalesce(new.tax_thb, 0) = 0 then new.price_thb := rate; end if;
  end if;
  -- the least this coach is paid for one private
  ms := (select private_min_share_thb from public.staff where id = new.coach_id);
  if ms is not null and (new.coach_share_thb is null or (tg_op = 'UPDATE' and old.coach_share_thb is not distinct from ms and new.coach_share_thb is not distinct from ms)) then
    calc := round((coalesce(new.price_thb, 0) - coalesce(new.fee_thb, 0) - coalesce(new.tax_thb, 0) + coalesce(new.extra_thb, 0) - coalesce(new.adds_thb, 0)) * coalesce(new.coach_pct, 50) / 100.0)::int;
    new.coach_share_thb := case when calc < ms then ms else null end;
  elsif ms is null and tg_op = 'UPDATE' and old.coach_id is distinct from new.coach_id and old.coach_share_thb is not distinct from new.coach_share_thb
     and old.coach_share_thb = (select private_min_share_thb from public.staff where id = old.coach_id) then
    new.coach_share_thb := null;  -- the minimum of the coach before, not this one
  end if;
  return new;
end $f$;

-- the AI shares privates fairly between free coaches: the coach is filling in, normal price
do $p$ declare d text; begin
  if to_regprocedure('public.ai_booking_auto(uuid)') is null then return; end if;
  d := pg_get_functiondef('public.ai_booking_auto(uuid)'::regprocedure);
  if position('own_rate' in d) > 0 then return; end if;
  if position('insert into public.privates (people, customer_id,' in d) = 0 then raise notice 'ai_booking_auto: older version, skipped'; return; end if;
  d := replace(d, 'insert into public.privates (people, customer_id,', 'insert into public.privates (own_rate, people, customer_id,');
  d := replace(d, 'values (greatest(coalesce(b.people, 1), 1), cu.id,', 'values (false, greatest(coalesce(b.people, 1), 1), cu.id,');
  if position('values (false, greatest' in d) = 0 then raise exception 'ai_booking_auto patch did not apply'; end if;
  execute d;
end $p$;

-- website: the first private with "any coach" is not the coach's own rate; a pack uses the coach's pack rate
do $p$ declare d text; begin
  if to_regprocedure('public.web_pkg_order(jsonb)') is null then return; end if;
  d := pg_get_functiondef('public.web_pkg_order(jsonb)'::regprocedure);
  if position('private_pack_rate_thb' in d) > 0 then return; end if;
  if position('if pr is not null and private.coach_rate((pr->>''coach'')::uuid) is not null and coalesce(k.visit_limit, 0) > 0 then' in d) = 0 then raise notice 'web_pkg_order: older version, skipped'; return; end if;
  d := replace(d, 'if pr is not null and private.coach_rate((pr->>''coach'')::uuid) is not null and coalesce(k.visit_limit, 0) > 0 then',
    'if pr is not null and not coalesce((pr->>''any'')::boolean, false) and (select case when coalesce(k.visit_limit, 1) > 1 then coalesce(s.private_pack_rate_thb, s.private_rate_thb) else s.private_rate_thb end from public.staff s where s.id = (pr->>''coach'')::uuid) is not null and coalesce(k.visit_limit, 0) > 0 then');
  d := replace(d, 'greatest(private.coach_rate((pr->>''coach'')::uuid) - round(k.price_thb::numeric / k.visit_limit)::int, 0)',
    'greatest((select case when coalesce(k.visit_limit, 1) > 1 then coalesce(s.private_pack_rate_thb, s.private_rate_thb) else s.private_rate_thb end from public.staff s where s.id = (pr->>''coach'')::uuid) - round(k.price_thb::numeric / k.visit_limit)::int, 0)');
  if position('private_pack_rate_thb' in d) = 0 then raise exception 'web_pkg_order patch did not apply'; end if;
  execute d;
end $p$;
do $p$ declare d text; begin
  if to_regprocedure('private.web_pkg_private(uuid)') is null then return; end if;
  d := pg_get_functiondef('private.web_pkg_private(uuid)'::regprocedure);
  if position('own_rate' in d) > 0 then return; end if;
  if position('insert into public.privates (customer_id, coach_id, preferred_coach_id,' in d) = 0 then raise notice 'web_pkg_private: older version, skipped'; return; end if;
  d := replace(d, 'insert into public.privates (customer_id, coach_id, preferred_coach_id,', 'insert into public.privates (own_rate, customer_id, coach_id, preferred_coach_id,');
  d := replace(d, 'values (o.customer_id, null, (r->>''coach'')::uuid,', 'values (case when coalesce((r->>''any'')::boolean, true) then false end, o.customer_id, null, (r->>''coach'')::uuid,');
  if position('case when coalesce((r->>''any'')::boolean, true) then false end' in d) = 0 then raise exception 'web_pkg_private patch did not apply'; end if;
  execute d;
end $p$;
notify pgrst, 'reload schema';
