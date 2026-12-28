-- Customers book and move privates themselves (features priv_instant and priv_self_move).
-- priv_instant: a private booked in the app is confirmed straight away when the coach (or, for any coach, a free coach) is free at that time.
-- priv_self_move: a customer moves their own confirmed private to a time their coach is free, up to private_rules.move_hours (default 3) before it starts.
-- Closer than that the app says to message the gym. Both patch the existing functions and skip cleanly where they are older or already patched.
do $$ declare d text; n text;
begin
  if to_regprocedure('public.customer_request_private(uuid,date,time without time zone,text,boolean,date,time without time zone)') is null then raise notice 'no customer_request_private, skipped'; return; end if;
  d := pg_get_functiondef('public.customer_request_private(uuid,date,time without time zone,text,boolean,date,time without time zone)'::regprocedure);
  if position('priv_instant' in d) > 0 then return; end if;
  if position('ch jsonb;
begin' in d) = 0 or position('  perform private.private_request_notice(v_id, ''in the app'');
  return v_id;' in d) = 0 then raise notice 'customer_request_private is a different version, skipped'; return; end if;
  n := replace(d, 'ch jsonb;
begin', 'ch jsonb; v_coach uuid;
begin');
  n := replace(n, '  perform private.private_request_notice(v_id, ''in the app'');
  return v_id;', '  if private.feature(''priv_instant'', false) then
    if p_coach is not null and to_char(p_time, ''HH24:MI'') = any (private.coach_free_times(p_coach, p_date, 60, v_id)) then v_coach := p_coach;
    elsif p_coach is null or coalesce(p_any, true) then
      select s.id into v_coach from private.bookable_coaches() s where to_char(p_time, ''HH24:MI'') = any (private.coach_free_times(s.id, p_date, 60, v_id))
        order by (select count(*) from public.privates x where x.coach_id = s.id and x.date = p_date and x.status <> ''cancelled''), random() limit 1;
    end if;
    if v_coach is not null then
      update public.privates set coach_id = v_coach, status = ''confirmed'',
        coach_pct = coalesce((select s.commission_pct from public.staff s where s.id = v_coach), coach_pct) where id = v_id;
      begin
        insert into public.notices (kind, customer_id, ref_id, title, detail)
        values (''private'', c.id, v_id, ''Private booked: '' || coalesce(c.name, ''Customer'') || '', '' || to_char(p_date, ''FMDy DD Mon'') || '' '' || to_char(p_time, ''HH24:MI''),
          ''Booked in the app with '' || coalesce((select s.name from public.staff s where s.id = v_coach), ''a coach'') || ''. Confirmed straight away because the coach was free.'');
      exception when others then null; end;
      return v_id;
    end if;
  end if;
  perform private.private_request_notice(v_id, ''in the app'');
  return v_id;');
  execute n;
end $$;

do $$ declare d text; n text;
begin
  if to_regprocedure('public.customer_ask_move(uuid,date,time without time zone,text)') is null then raise notice 'no customer_ask_move, skipped'; return; end if;
  d := pg_get_functiondef('public.customer_ask_move(uuid,date,time without time zone,text)'::regprocedure);
  if position('priv_self_move' in d) > 0 then return; end if;
  if position('p public.privates%rowtype;
begin' in d) = 0 or position('  update public.privates set reschedule = jsonb_build_object(' in d) = 0 then raise notice 'customer_ask_move is a different version, skipped'; return; end if;
  n := replace(d, 'p public.privates%rowtype;
begin', 'p public.privates%rowtype; v_hours int; v_nm text;
begin');
  n := replace(n, '  update public.privates set reschedule = jsonb_build_object(', '  if private.feature(''priv_self_move'', false) then
    v_hours := greatest(0, coalesce((select (value::jsonb->>''move_hours'')::int from public.app_settings where key = ''private_rules''), 3));
    if now() > ((p.date + p.start_time) at time zone private.tz()) - make_interval(hours => v_hours) then
      raise exception ''Your private starts in less than % hours, so it cannot be moved in the app. Message us and we will see if we can help, but we cannot promise. If it cannot be moved, you may lose the session and what you paid for it.'', v_hours;
    end if;
    if p.coach_id is null or not (to_char(p_time, ''HH24:MI'') = any (private.coach_free_times(p.coach_id, p_date, coalesce(p.minutes, 60), p.id))) then
      raise exception ''Your coach is not free at % on %. Choose another time, or message us.'', to_char(p_time, ''HH24:MI''), to_char(p_date, ''DD Mon'');
    end if;
    update public.privates set date = p_date, start_time = p_time, reschedule = null where id = p.id;
    select name into v_nm from public.customers where id = v_customer;
    begin
      insert into public.notices (kind, customer_id, ref_id, title, detail)
      values (''private'', v_customer, p.id, ''Private moved: '' || coalesce(v_nm, ''Customer'') || '', now '' || to_char(p_date, ''FMDy DD Mon'') || '' '' || to_char(p_time, ''HH24:MI''),
        ''Moved in the app by the customer from '' || to_char(p.date, ''FMDy DD Mon'') || '' '' || to_char(p.start_time, ''HH24:MI'') || ''. The coach was free.'');
    exception when others then null; end;
    return;
  end if;
  update public.privates set reschedule = jsonb_build_object(');
  execute n;
end $$;
notify pgrst, 'reload schema';
