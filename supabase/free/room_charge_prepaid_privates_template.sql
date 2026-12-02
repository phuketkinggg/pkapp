delete from mf.template where name like 'room_charge_prepaid_privates:%';
insert into mf.template (ord, phase, kind, name, sql) values (1005801, 10, 'patch', 'room_charge_prepaid_privates:1005801', $TPL$do $p$
declare d text; n text;
begin
  if to_regprocedure('__Q__.stay_chargeable(uuid)') is null or to_regprocedure('__Q__.stay_reopen(uuid)') is null then
    raise notice 'needs room_charge_prepaid.sql, skipped'; return; end if;

  -- privates charged to the room
  if to_regprocedure('__Q__.private_room_charge()') is not null then
    d := pg_get_functiondef('__Q__.private_room_charge()'::regprocedure);
    if position('stay_reopen' in d) > 0 then raise notice 'private_room_charge already done'; else
      n := regexp_replace(d, 'and not s\.settled(\s+)and s\.check_in <= new\.date', 'and (not s.settled or __Q__.stay_chargeable(s.id))\1and s.check_in <= new.date');
      n := replace(n, 'so the private cannot go on a room bill.''; end if;', 'so the private cannot go on a room bill.''; end if;
  perform __Q__.stay_reopen(v_stay);');
      if n = d or position('stay_chargeable' in n) = 0 or position('stay_reopen' in n) = 0 then raise notice 'private_room_charge is a different version, skipped';
      else execute n; end if;
    end if;
  end if;

  -- packages charged to the room
  if to_regprocedure('__Q__.charge_purchase_to_room()') is not null then
    d := pg_get_functiondef('__Q__.charge_purchase_to_room()'::regprocedure);
    if position('stay_reopen' in d) > 0 then raise notice 'charge_purchase_to_room already done'; else
      n := replace(d, 'where s.id = new.for_stay and s.status in (''booked'',''in'') and not s.settled;', 'where s.id = new.for_stay and s.status in (''booked'',''in'') and (not s.settled or __Q__.stay_chargeable(s.id));');
      n := regexp_replace(n, 'and not s\.settled(\s+)and s\.check_in <= v_today', 'and (not s.settled or __Q__.stay_chargeable(s.id))\1and s.check_in <= v_today');
      n := regexp_replace(n, '(so it cannot go on a room bill\.'';\s+end if;)', '\1
  perform __Q__.stay_reopen(v_stay);');
      if n = d or position('stay_reopen' in n) = 0 then raise notice 'charge_purchase_to_room is a different version, skipped';
      else execute n; end if;
    end if;
  end if;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'room_charge_prepaid_privates:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
