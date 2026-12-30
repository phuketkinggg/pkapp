-- Housekeeping: "Guest wants it cleaned tomorrow". The cleaner taps it on a room: no clean today, and tomorrow the room
-- gets the clean it was due today (light, full or deep), whatever the cleaning rules say for tomorrow.
-- Stored as two requests: no_clean today (note 'tomorrow') and extra_clean tomorrow (note 'moved:<kind>').
-- Edits hk_request_add by text replacement, checks it applied, skips cleanly where a database has an older version.
do $m$
declare d text; n text;
begin
  if to_regprocedure('public.hk_request_add(uuid,text,integer,text)') is null then raise notice 'hk_request_add missing, skipped'; return; end if;
  d := pg_get_functiondef('public.hk_request_add(uuid,text,integer,text)'::regprocedure);
  if position('clean_tomorrow' in d) > 0 then return; end if;
  n := replace(d, $q$if p_kind not in ('extra_clean','no_clean','towels','other','minibar') then raise exception 'That request is not known.'; end if;$q$,
    $q$if p_kind not in ('extra_clean','no_clean','towels','other','minibar','clean_tomorrow') then raise exception 'That request is not known.'; end if;$q$);
  n := replace(n, $q$if p_kind = 'other' and coalesce(btrim(p_note),'') = '' then raise exception 'Write what the guest asked for.'; end if;$q$,
    $q$if p_kind = 'other' and coalesce(btrim(p_note),'') = '' then raise exception 'Write what the guest asked for.'; end if;
  if p_kind = 'clean_tomorrow' then
    select s.id into v_stay from public.stays s where s.room_id = p_room and s.status in ('booked','in') and s.check_in <= v_today and v_today <= s.check_out order by s.check_in desc limit 1;
    update public.room_requests set status = 'cancelled', done_at = now()
      where room_id = p_room and day in (v_today, v_today + 1) and status = 'open' and kind in ('extra_clean','no_clean');
    insert into public.room_requests (room_id, stay_id, kind, note, day, source, created_by)
      values (p_room, v_stay, 'no_clean', 'tomorrow', v_today, 'staff', auth.uid());
    insert into public.room_requests (room_id, stay_id, kind, note, day, source, created_by)
      values (p_room, v_stay, 'extra_clean', 'moved:' || case when p_note in ('light','full','deep') then p_note else 'light' end, v_today + 1, 'staff', auth.uid())
      returning id into v_id;
    return v_id;
  end if;$q$);
  if n = d or position('clean_tomorrow''' in n) = 0 or position('moved:' in n) = 0 then raise notice 'hk_request_add: older version, skipped'; return; end if;
  execute n;
end $m$;
notify pgrst, 'reload schema';
