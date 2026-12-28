insert into mf.template (ord, phase, kind, name, sql) values (1010401, 10, 'patch', 'priv_self_book:1010401', $TPL$do $$ declare d text; n text;
begin
  if to_regprocedure('__P__.customer_request_private(uuid,date,time without time zone,text,boolean,date,time without time zone)') is null then raise notice 'no customer_request_private, skipped'; return; end if;
  d := pg_get_functiondef('__P__.customer_request_private(uuid,date,time without time zone,text,boolean,date,time without time zone)'::regprocedure);
  if position('priv_instant' in d) > 0 then return; end if;
  if position('ch jsonb;
begin' in d) = 0 or position('  perform __Q__.private_request_notice(v_id, ''in the app'');
  return v_id;' in d) = 0 then raise notice 'customer_request_private is a different version, skipped'; return; end if;
  n := replace(d, 'ch jsonb;
begin', 'ch jsonb; v_coach uuid;
begin');
  n := replace(n, '  perform __Q__.private_request_notice(v_id, ''in the app'');
  return v_id;', '  if __Q__.feature(''priv_instant'', false) then
    if p_coach is not null and to_char(p_time, ''HH24:MI'') = any (__Q__.coach_free_times(p_coach, p_date, 60, v_id)) then v_coach := p_coach;
    elsif p_coach is null or coalesce(p_any, true) then
      select s.id into v_coach from __Q__.bookable_coaches() s where to_char(p_time, ''HH24:MI'') = any (__Q__.coach_free_times(s.id, p_date, 60, v_id))
        order by (select count(*) from __P__.privates x where x.coach_id = s.id and x.date = p_date and x.status <> ''cancelled''), random() limit 1;
    end if;
    if v_coach is not null then
      update __P__.privates set coach_id = v_coach, status = ''confirmed'',
        coach_pct = coalesce((select s.commission_pct from __P__.staff s where s.id = v_coach), coach_pct) where id = v_id;
      begin
        insert into __P__.notices (kind, customer_id, ref_id, title, detail)
        values (''private'', c.id, v_id, ''Private booked: '' || coalesce(c.name, ''Customer'') || '', '' || to_char(p_date, ''FMDy DD Mon'') || '' '' || to_char(p_time, ''HH24:MI''),
          ''Booked in the app with '' || coalesce((select s.name from __P__.staff s where s.id = v_coach), ''a coach'') || ''. Confirmed straight away because the coach was free.'');
      exception when others then null; end;
      return v_id;
    end if;
  end if;
  perform __Q__.private_request_notice(v_id, ''in the app'');
  return v_id;');
  execute n;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010402, 10, 'patch', 'priv_self_book:1010402', $TPL$do $$ declare d text; n text;
begin
  if to_regprocedure('__P__.customer_ask_move(uuid,date,time without time zone,text)') is null then raise notice 'no customer_ask_move, skipped'; return; end if;
  d := pg_get_functiondef('__P__.customer_ask_move(uuid,date,time without time zone,text)'::regprocedure);
  if position('priv_self_move' in d) > 0 then return; end if;
  if position('p __P__.privates%rowtype;
begin' in d) = 0 or position('  update __P__.privates set reschedule = jsonb_build_object(' in d) = 0 then raise notice 'customer_ask_move is a different version, skipped'; return; end if;
  n := replace(d, 'p __P__.privates%rowtype;
begin', 'p __P__.privates%rowtype; v_hours int; v_nm text;
begin');
  n := replace(n, '  update __P__.privates set reschedule = jsonb_build_object(', '  if __Q__.feature(''priv_self_move'', false) then
    v_hours := greatest(0, coalesce((select (value::jsonb->>''move_hours'')::int from __P__.app_settings where key = ''private_rules''), 3));
    if now() > ((p.date + p.start_time) at time zone __Q__.tz()) - make_interval(hours => v_hours) then
      raise exception ''Your private starts in less than % hours, so it cannot be moved in the app. Message us and we will see if we can help, but we cannot promise. If it cannot be moved, you may lose the session and what you paid for it.'', v_hours;
    end if;
    if p.coach_id is null or not (to_char(p_time, ''HH24:MI'') = any (__Q__.coach_free_times(p.coach_id, p_date, coalesce(p.minutes, 60), p.id))) then
      raise exception ''Your coach is not free at % on %. Choose another time, or message us.'', to_char(p_time, ''HH24:MI''), to_char(p_date, ''DD Mon'');
    end if;
    update __P__.privates set date = p_date, start_time = p_time, reschedule = null where id = p.id;
    select name into v_nm from __P__.customers where id = v_customer;
    begin
      insert into __P__.notices (kind, customer_id, ref_id, title, detail)
      values (''private'', v_customer, p.id, ''Private moved: '' || coalesce(v_nm, ''Customer'') || '', now '' || to_char(p_date, ''FMDy DD Mon'') || '' '' || to_char(p_time, ''HH24:MI''),
        ''Moved in the app by the customer from '' || to_char(p.date, ''FMDy DD Mon'') || '' '' || to_char(p.start_time, ''HH24:MI'') || ''. The coach was free.'');
    exception when others then null; end;
    return;
  end if;
  update __P__.privates set reschedule = jsonb_build_object(');
  execute n;
end $$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'priv_self_book:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
