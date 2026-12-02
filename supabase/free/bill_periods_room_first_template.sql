delete from mf.template where name like 'bill_periods_room_first:%';
insert into mf.template (ord, phase, kind, name, sql) values (1005901, 10, 'patch', 'bill_periods_room_first:1005901', $TPL$do $p$
declare d text; n text;
begin
  if to_regprocedure('__P__.stay_close_period(uuid,date,text)') is null then raise notice 'no weekly bills here, skipped'; return; end if;
  d := pg_get_functiondef('__P__.stay_close_period(uuid,date,text)'::regprocedure);
  if position('room_first' in d) > 0 then raise notice 'already done'; return; end if;
  n := replace(d, '  credit := least(greatest(0, credit_pool - credit_used), room + ch_all);',
'  /* room_first: paid ahead goes to this part''s room, then what is left of the room for the rest of the stay, and only the rest to bill items */
  credit := least(greatest(0, credit_pool - credit_used), room)
    + least(ch_all, greatest(0, credit_pool - credit_used - room - greatest(0, coalesce(s.room_price_thb, 0) - room_before - room)));');
  if n = d then raise notice 'stay_close_period is a different version, skipped'; return; end if;
  execute n;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'bill_periods_room_first:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
