insert into mf.template (ord, phase, kind, name, sql) values (313101, 3, 'patch', 'coach_rate_more:313101', $TPL$alter table __P__.staff add column if not exists private_pack_rate_thb int;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (313102, 3, 'patch', 'coach_rate_more:313102', $TPL$alter table __P__.staff add column if not exists private_min_share_thb int;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (313103, 3, 'patch', 'coach_rate_more:313103', $TPL$grant select (private_pack_rate_thb, private_min_share_thb) on __P__.staff to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (313104, 3, 'patch', 'coach_rate_more:313104', $TPL$alter table __P__.privates add column if not exists own_rate boolean;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413201, 4, 'patch', 'coach_rate_more:413201', $TPL$create or replace function __Q__.coach_rate_for(p_coach uuid, p_purchase uuid) returns int
language sql stable security definer set search_path to '' as $f$
  select case when p_purchase is not null and coalesce((select visit_limit from __P__.purchases where id = p_purchase), 1) > 1
    then coalesce(s.private_pack_rate_thb, s.private_rate_thb) else s.private_rate_thb end
  from __P__.staff s where s.id = p_coach
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (413202, 4, 'patch', 'coach_rate_more:413202', $TPL$create or replace function __Q__.private_rate_trg() returns trigger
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
  rate := case when new.own_rate is false then null else __Q__.coach_rate_for(coalesce(new.coach_id, new.preferred_coach_id), new.purchase_id) end;
  if new.purchase_id is not null then
    new.extra_thb := case when rate is not null then greatest(rate - coalesce(new.price_thb, 0), 0) else 0 end;
    if new.extra_thb = 0 then new.extra_paid := false; new.extra_method := null; end if;
  else
    new.extra_thb := 0; new.extra_paid := false; new.extra_method := null;
    -- paid direct (no agency): the coach's own price
    direct := new.source_id is null or exists (select 1 from __P__.booking_sources b where b.id = new.source_id and lower(b.name) = 'direct');
    if rate is not null and direct and not coalesce(new.paid, false) and coalesce(new.fee_thb, 0) = 0 and coalesce(new.tax_thb, 0) = 0 then new.price_thb := rate; end if;
  end if;
  -- the least this coach is paid for one private
  ms := (select private_min_share_thb from __P__.staff where id = new.coach_id);
  if ms is not null and (new.coach_share_thb is null or (tg_op = 'UPDATE' and old.coach_share_thb is not distinct from ms and new.coach_share_thb is not distinct from ms)) then
    calc := round((coalesce(new.price_thb, 0) - coalesce(new.fee_thb, 0) - coalesce(new.tax_thb, 0) + coalesce(new.extra_thb, 0) - coalesce(new.adds_thb, 0)) * coalesce(new.coach_pct, 50) / 100.0)::int;
    new.coach_share_thb := case when calc < ms then ms else null end;
  elsif ms is null and tg_op = 'UPDATE' and old.coach_id is distinct from new.coach_id and old.coach_share_thb is not distinct from new.coach_share_thb
     and old.coach_share_thb = (select private_min_share_thb from __P__.staff where id = old.coach_id) then
    new.coach_share_thb := null;  -- the minimum of the coach before, not this one
  end if;
  return new;
end $f$;$TPL$);
