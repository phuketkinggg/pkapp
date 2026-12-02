-- Charge to room for guests who paid their room in advance, for privates and package sales too (the till already does this, room_charge_prepaid.sql).
-- A guest who paid the whole stay online has a settled bill; a private or a package charged to the room now goes on it and opens the bill again,
-- without touching the payments already made. Needs room_charge_prepaid.sql; where a function is a different version it skips with a notice.
do $p$
declare d text; n text;
begin
  if to_regprocedure('private.stay_chargeable(uuid)') is null or to_regprocedure('private.stay_reopen(uuid)') is null then
    raise notice 'needs room_charge_prepaid.sql, skipped'; return; end if;

  -- privates charged to the room
  if to_regprocedure('private.private_room_charge()') is not null then
    d := pg_get_functiondef('private.private_room_charge()'::regprocedure);
    if position('stay_reopen' in d) > 0 then raise notice 'private_room_charge already done'; else
      n := regexp_replace(d, 'and not s\.settled(\s+)and s\.check_in <= new\.date', 'and (not s.settled or private.stay_chargeable(s.id))\1and s.check_in <= new.date');
      n := replace(n, 'so the private cannot go on a room bill.''; end if;', 'so the private cannot go on a room bill.''; end if;
  perform private.stay_reopen(v_stay);');
      if n = d or position('stay_chargeable' in n) = 0 or position('stay_reopen' in n) = 0 then raise notice 'private_room_charge is a different version, skipped';
      else execute n; end if;
    end if;
  end if;

  -- packages charged to the room
  if to_regprocedure('private.charge_purchase_to_room()') is not null then
    d := pg_get_functiondef('private.charge_purchase_to_room()'::regprocedure);
    if position('stay_reopen' in d) > 0 then raise notice 'charge_purchase_to_room already done'; else
      n := replace(d, 'where s.id = new.for_stay and s.status in (''booked'',''in'') and not s.settled;', 'where s.id = new.for_stay and s.status in (''booked'',''in'') and (not s.settled or private.stay_chargeable(s.id));');
      n := regexp_replace(n, 'and not s\.settled(\s+)and s\.check_in <= v_today', 'and (not s.settled or private.stay_chargeable(s.id))\1and s.check_in <= v_today');
      n := regexp_replace(n, '(so it cannot go on a room bill\.'';\s+end if;)', '\1
  perform private.stay_reopen(v_stay);');
      if n = d or position('stay_reopen' in n) = 0 then raise notice 'charge_purchase_to_room is a different version, skipped';
      else execute n; end if;
    end if;
  end if;
end $p$;
