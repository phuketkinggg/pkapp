-- Class head count (feature class_headcount, off unless a business turns it on).
-- A check in can carry people with them (a group of 4 walks in: check in the lead with 3 more), so the class number counts all 4.
-- The coach sees how many should be in each class and who, and can tell the front desk when the room does not match.
alter table public.checkins add column if not exists extra int not null default 0;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'checkins_extra_range' and conrelid = 'public.checkins'::regclass) then
    alter table public.checkins add constraint checkins_extra_range check (extra between 0 and 30);
  end if;
end $$;

-- notices can be a head count
do $$
declare d text; n text;
begin
  select pg_get_constraintdef(oid), conname into d, n from pg_constraint
    where conrelid = 'public.notices'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%kind%' limit 1;
  if d is not null and position('headcount' in d) = 0 and position('ARRAY[' in d) > 0 then
    execute 'alter table public.notices drop constraint ' || quote_ident(n);
    execute 'alter table public.notices add constraint ' || quote_ident(n) || ' ' || replace(d, 'ARRAY[', 'ARRAY[''headcount''::text, ');
  end if;
end $$;

-- the desk sets how many people came with a check in
create or replace function public.checkin_set_extra(p_checkin uuid, p_extra int) returns int
language plpgsql security definer set search_path to '' as $f$
declare v int := greatest(0, least(30, coalesce(p_extra, 0)));
begin
  if coalesce(private.staff_role(), '') not in ('manager', 'admin', 'front_desk', 'resort') then raise exception 'Only front desk or a manager can do this.'; end if;
  update public.checkins set extra = v where id = p_checkin;
  if not found then raise exception 'That check in was not found.'; end if;
  return v;
end $f$;

-- who should be in a class today: the coach, the desk and managers
create or replace function public.class_headcount(p_class uuid, p_day date default null) returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare v_day date := coalesce(p_day, (now() at time zone private.tz())::date); c public.classes;
begin
  if coalesce(private.staff_role(), '') not in ('manager', 'admin', 'front_desk', 'resort') and private.coach_id() is null then raise exception 'Not allowed.'; end if;
  if not private.feature('class_headcount', false) then raise exception 'Head count is turned off.'; end if;
  select * into c from public.classes where id = p_class;
  if c.id is null then raise exception 'That class was not found.'; end if;
  return jsonb_build_object('class', c.title, 'time', to_char(c.start_time, 'HH24:MI'), 'day', v_day,
    'expected', coalesce((select sum(1 + k.extra) from public.checkins k where k.class_id = p_class and k.day = v_day), 0),
    'people', coalesce((select jsonb_agg(jsonb_build_object('name', cu.name, 'extra', k.extra, 'at', to_char(k.checked_in_at at time zone private.tz(), 'HH24:MI')) order by k.checked_in_at)
      from public.checkins k join public.customers cu on cu.id = k.customer_id where k.class_id = p_class and k.day = v_day), '[]'::jsonb));
end $f$;

-- the coach counted the room and it does not match: tell the front desk
create or replace function public.headcount_report(p_class uuid, p_counted int) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare v_day date := (now() at time zone private.tz())::date; c public.classes; v_exp int; v_who text; v_n int := greatest(0, least(500, coalesce(p_counted, 0)));
begin
  if coalesce(private.staff_role(), '') not in ('manager', 'admin', 'front_desk', 'resort') and private.coach_id() is null then raise exception 'Not allowed.'; end if;
  if not private.feature('class_headcount', false) then raise exception 'Head count is turned off.'; end if;
  select * into c from public.classes where id = p_class;
  if c.id is null then raise exception 'That class was not found.'; end if;
  select coalesce(sum(1 + k.extra), 0) into v_exp from public.checkins k where k.class_id = p_class and k.day = v_day;
  select s.name into v_who from public.staff s where s.user_id = (select auth.uid()) limit 1;
  insert into public.notices (kind, ref_id, title, detail) values ('headcount', p_class,
    'Head count: ' || coalesce(to_char(c.start_time, 'HH24:MI') || ' ', '') || c.title,
    coalesce(v_who, 'The coach') || ' counted ' || v_n || ' in the class, ' || v_exp || ' checked in. '
      || case when v_n > v_exp then (v_n - v_exp) || ' more than checked in: find who has not checked in or not paid.'
              when v_n < v_exp then (v_exp - v_n) || ' fewer than checked in: someone may be checked in for the wrong class.'
              else 'The numbers match.' end);
  return jsonb_build_object('counted', v_n, 'expected', v_exp);
end $f$;

-- every class today with its head count, for the coach app
create or replace function public.headcount_today() returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare v_day date := (now() at time zone private.tz())::date;
begin
  if coalesce(private.staff_role(), '') not in ('manager', 'admin', 'front_desk', 'resort') and private.coach_id() is null then raise exception 'Not allowed.'; end if;
  if not private.feature('class_headcount', false) then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'time', to_char(c.start_time, 'HH24:MI'), 'title', c.title,
      'expected', coalesce((select sum(1 + k.extra) from public.checkins k where k.class_id = c.id and k.day = v_day), 0),
      'people', coalesce((select jsonb_agg(jsonb_build_object('name', cu.name, 'extra', k.extra) order by k.checked_in_at)
        from public.checkins k join public.customers cu on cu.id = k.customer_id where k.class_id = c.id and k.day = v_day), '[]'::jsonb))
      order by c.start_time)
    from public.classes c where c.day = extract(isodow from v_day)::int - 1 and not coalesce(c.no_checkin, false)
      and not (c.off_from is not null and v_day between c.off_from and coalesce(c.off_to, c.off_from))), '[]'::jsonb);
end $f$;

notify pgrst, 'reload schema';
