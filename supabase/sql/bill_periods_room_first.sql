-- Weekly room bills (feature bill_weekly): money paid ahead goes to the room first. Only money beyond the whole room price pays for
-- things added to the bill (mini bar, cafe, privates). Before, a guest who paid the whole stay ahead had their weekly extras taken
-- out of the room money, and then owed room at the end. Needs bill_periods.sql; where stay_close_period is different it skips.
do $p$
declare d text; n text;
begin
  if to_regprocedure('public.stay_close_period(uuid,date,text)') is null then raise notice 'no weekly bills here, skipped'; return; end if;
  d := pg_get_functiondef('public.stay_close_period(uuid,date,text)'::regprocedure);
  if position('room_first' in d) > 0 then raise notice 'already done'; return; end if;
  n := replace(d, '  credit := least(greatest(0, credit_pool - credit_used), room + ch_all);',
'  /* room_first: paid ahead goes to this part''s room, then what is left of the room for the rest of the stay, and only the rest to bill items */
  credit := least(greatest(0, credit_pool - credit_used), room)
    + least(ch_all, greatest(0, credit_pool - credit_used - room - greatest(0, coalesce(s.room_price_thb, 0) - room_before - room)));');
  if n = d then raise notice 'stay_close_period is a different version, skipped'; return; end if;
  execute n;
end $p$;
