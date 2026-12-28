insert into mf.template (ord, phase, kind, name, sql) values (411601, 4, 'patch', 'web_hold_timer:411601', $TPL$create or replace function __Q__.web_hold_min() returns integer language sql stable security definer set search_path to '' as $f$
  select case when __Q__.feature('stay_hold_timer', true)
    then greatest(5, least(60, coalesce((select nullif(value::jsonb->>'hold_min','')::int from __P__.app_settings where key = 'stay_offer'), 15)))
    else 31 end
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010601, 10, 'patch', 'web_hold_timer:1010601', $TPL$do $$ declare d text; n text;
begin
  if to_regprocedure('__P__.web_reserve(uuid,date,date,integer,text,text,text,text,text)') is null then raise notice 'no web_reserve, skipped'; return; end if;
  d := pg_get_functiondef('__P__.web_reserve(uuid,date,date,integer,text,text,text,text,text)'::regprocedure);
  if position('web_hold_min' in d) > 0 then return; end if;
  if position('now() + interval ''31 minutes'')
  returning id into v_stay;' in d) = 0 or position('update __P__.stays set hold_until = now() + interval ''31 minutes'', room_price_thb = p_price where id = v_stay;' in d) = 0 then
    raise notice 'web_reserve is a different version, skipped'; return; end if;
  n := replace(d, 'now() + interval ''31 minutes'')
  returning id into v_stay;', 'now() + make_interval(mins => __Q__.web_hold_min()))
  returning id into v_stay;');
  n := replace(n, 'update __P__.stays set hold_until = now() + interval ''31 minutes'', room_price_thb = p_price where id = v_stay;',
    'update __P__.stays set room_price_thb = p_price, hold_until = case when __Q__.feature(''stay_hold_timer'', true) then hold_until else now() + interval ''31 minutes'' end where id = v_stay;');
  execute n;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010602, 10, 'patch', 'web_hold_timer:1010602', $TPL$do $$ declare d text; n text; a text := '''stay'' then
    select customer_id into cid from __P__.stays where id = p_id;
';
begin
  if to_regprocedure('__P__.stripe_record(text,text,uuid,integer,text)') is null then raise notice 'no stripe_record, skipped'; return; end if;
  d := pg_get_functiondef('__P__.stripe_record(text,text,uuid,integer,text)'::regprocedure);
  if position('Paid after the hold ran out' in d) > 0 then return; end if;
  if position(a in d) = 0 then raise notice 'stripe_record is a different version, skipped'; return; end if;
  n := replace(d, a, a || '    -- paid after the hold ran out (the booking was let go): keep it when the room is still free, else tell the front desk
    if exists (select 1 from __P__.stays w0 where w0.id = p_id and w0.status = ''cancelled'' and w0.hold_until is null and w0.external_id like ''web:%''
        and coalesce(w0.app_paid_thb, 0) = 0 and w0.notes like ''%not paid in time%'') then
      if not exists (select 1 from __P__.stays w1, __P__.stays w2 where w1.id = p_id and w2.room_id = w1.room_id and w2.id <> w1.id
          and w2.status not in (''cancelled'', ''out'') and w2.check_in < w1.check_out and w2.check_out > w1.check_in) then
        update __P__.stays set status = ''booked'', hold_until = now(), notes = coalesce(notes, '''') || '' Paid after the hold ran out; the room was still free, so the booking was kept.'' where id = p_id;
        update __P__.purchases set cancelled = false where for_stay = p_id and ordered_in_app and cancelled;
      else
        insert into __P__.notices (kind, customer_id, ref_id, title, detail)
          select ''stay'', w3.customer_id, w3.id, ''Paid late, room taken: '' || w4.name || '', '' || w5.name,
            ''They paid '' || to_char(p_amount, ''FM999,999,990'') || '' THB online after their hold ran out, and the room was booked by someone else meanwhile. Move them to another room or refund them.''
          from __P__.stays w3 join __P__.customers w4 on w4.id = w3.customer_id join __P__.rooms w5 on w5.id = w3.room_id where w3.id = p_id;
      end if;
    end if;
');
  execute n;
end $$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'web_hold_timer:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
