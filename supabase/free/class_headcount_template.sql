insert into mf.template (ord, phase, kind, name, sql) values (311901, 3, 'patch', 'class_headcount:311901', $TPL$alter table __P__.checkins add column if not exists extra int not null default 0;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010901, 10, 'patch', 'class_headcount:1010901', $TPL$do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'checkins_extra_range' and conrelid = '__P__.checkins'::regclass) then
    alter table __P__.checkins add constraint checkins_extra_range check (extra between 0 and 30);
  end if;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010902, 10, 'patch', 'class_headcount:1010902', $TPL$do $$
declare d text; n text;
begin
  select pg_get_constraintdef(oid), conname into d, n from pg_constraint
    where conrelid = '__P__.notices'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%kind%' limit 1;
  if d is not null and position('headcount' in d) = 0 and position('ARRAY[' in d) > 0 then
    execute 'alter table __P__.notices drop constraint ' || quote_ident(n);
    execute 'alter table __P__.notices add constraint ' || quote_ident(n) || ' ' || replace(d, 'ARRAY[', 'ARRAY[''headcount''::text, ');
  end if;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411901, 4, 'patch', 'class_headcount:411901', $TPL$create or replace function __P__.checkin_set_extra(p_checkin uuid, p_extra int) returns int
language plpgsql security definer set search_path to '' as $f$
declare v int := greatest(0, least(30, coalesce(p_extra, 0)));
begin
  if coalesce(__Q__.staff_role(), '') not in ('manager', 'admin', 'front_desk', 'resort') then raise exception 'Only front desk or a manager can do this.'; end if;
  update __P__.checkins set extra = v where id = p_checkin;
  if not found then raise exception 'That check in was not found.'; end if;
  return v;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411902, 4, 'patch', 'class_headcount:411902', $TPL$create or replace function __P__.class_headcount(p_class uuid, p_day date default null) returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare v_day date := coalesce(p_day, (now() at time zone __Q__.tz())::date); c __P__.classes;
begin
  if coalesce(__Q__.staff_role(), '') not in ('manager', 'admin', 'front_desk', 'resort') and __Q__.coach_id() is null then raise exception 'Not allowed.'; end if;
  if not __Q__.feature('class_headcount', false) then raise exception 'Head count is turned off.'; end if;
  select * into c from __P__.classes where id = p_class;
  if c.id is null then raise exception 'That class was not found.'; end if;
  return jsonb_build_object('class', c.title, 'time', to_char(c.start_time, 'HH24:MI'), 'day', v_day,
    'expected', coalesce((select sum(1 + k.extra) from __P__.checkins k where k.class_id = p_class and k.day = v_day), 0),
    'people', coalesce((select jsonb_agg(jsonb_build_object('name', cu.name, 'extra', k.extra, 'at', to_char(k.checked_in_at at time zone __Q__.tz(), 'HH24:MI')) order by k.checked_in_at)
      from __P__.checkins k join __P__.customers cu on cu.id = k.customer_id where k.class_id = p_class and k.day = v_day), '[]'::jsonb));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411903, 4, 'patch', 'class_headcount:411903', $TPL$create or replace function __P__.headcount_report(p_class uuid, p_counted int) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare v_day date := (now() at time zone __Q__.tz())::date; c __P__.classes; v_exp int; v_who text; v_n int := greatest(0, least(500, coalesce(p_counted, 0)));
begin
  if coalesce(__Q__.staff_role(), '') not in ('manager', 'admin', 'front_desk', 'resort') and __Q__.coach_id() is null then raise exception 'Not allowed.'; end if;
  if not __Q__.feature('class_headcount', false) then raise exception 'Head count is turned off.'; end if;
  select * into c from __P__.classes where id = p_class;
  if c.id is null then raise exception 'That class was not found.'; end if;
  select coalesce(sum(1 + k.extra), 0) into v_exp from __P__.checkins k where k.class_id = p_class and k.day = v_day;
  select s.name into v_who from __P__.staff s where s.user_id = (select auth.uid()) limit 1;
  insert into __P__.notices (kind, ref_id, title, detail) values ('headcount', p_class,
    'Head count: ' || coalesce(to_char(c.start_time, 'HH24:MI') || ' ', '') || c.title,
    coalesce(v_who, 'The coach') || ' counted ' || v_n || ' in the class, ' || v_exp || ' checked in. '
      || case when v_n > v_exp then (v_n - v_exp) || ' more than checked in: find who has not checked in or not paid.'
              when v_n < v_exp then (v_exp - v_n) || ' fewer than checked in: someone may be checked in for the wrong class.'
              else 'The numbers match.' end);
  return jsonb_build_object('counted', v_n, 'expected', v_exp);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411904, 4, 'patch', 'class_headcount:411904', $TPL$create or replace function __P__.headcount_today() returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare v_day date := (now() at time zone __Q__.tz())::date;
begin
  if coalesce(__Q__.staff_role(), '') not in ('manager', 'admin', 'front_desk', 'resort') and __Q__.coach_id() is null then raise exception 'Not allowed.'; end if;
  if not __Q__.feature('class_headcount', false) then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'time', to_char(c.start_time, 'HH24:MI'), 'title', c.title,
      'expected', coalesce((select sum(1 + k.extra) from __P__.checkins k where k.class_id = c.id and k.day = v_day), 0),
      'people', coalesce((select jsonb_agg(jsonb_build_object('name', cu.name, 'extra', k.extra) order by k.checked_in_at)
        from __P__.checkins k join __P__.customers cu on cu.id = k.customer_id where k.class_id = c.id and k.day = v_day), '[]'::jsonb))
      order by c.start_time)
    from __P__.classes c where c.day = extract(isodow from v_day)::int - 1 and not coalesce(c.no_checkin, false)
      and not (c.off_from is not null and v_day between c.off_from and coalesce(c.off_to, c.off_from))), '[]'::jsonb);
end $f$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'class_headcount:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
