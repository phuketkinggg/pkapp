insert into mf.template (ord, phase, kind, name, sql) values (311961, 3, 'patch', 'lunch_float:311961', $TPL$alter table __P__.staff add column if not exists lunch_float boolean not null default false;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (311962, 3, 'patch', 'lunch_float:311962', $TPL$create table if not exists __P__.staff_lunch (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references __P__.staff(id) on delete cascade,
  day date not null,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  over_min int);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010961, 10, 'patch', 'lunch_float:1010961', $TPL$create index if not exists staff_lunch_staff_day on __P__.staff_lunch (staff_id, day);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (311963, 3, 'patch', 'lunch_float:311963', $TPL$alter table __P__.staff_lunch enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010962, 10, 'patch', 'lunch_float:1010962', $TPL$do $$ begin
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'staff_lunch' and policyname = 'staff_lunch_mgr') then
    create policy staff_lunch_mgr on __P__.staff_lunch for select to authenticated using (coalesce(__Q__.staff_role(), '') in ('manager', 'admin'));
  end if;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010963, 10, 'patch', 'lunch_float:1010963', $TPL$do $$
declare d text; n text;
begin
  select pg_get_constraintdef(oid), conname into d, n from pg_constraint
    where conrelid = '__P__.notices'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%kind%' limit 1;
  if d is not null and position('''lunch''' in d) = 0 and position('ARRAY[' in d) > 0 then
    execute 'alter table __P__.notices drop constraint ' || quote_ident(n);
    execute 'alter table __P__.notices add constraint ' || quote_ident(n) || ' ' || replace(d, 'ARRAY[', 'ARRAY[''lunch''::text, ');
  end if;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411961, 4, 'patch', 'lunch_float:411961', $TPL$create or replace function __P__.staff_lunch_today() returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare me uuid := __Q__.my_staff_id(); t date := __Q__.bkk_today(); l __P__.staff_lunch;
begin
  if me is null or not __Q__.feature('lunch_float', false) or not exists (select 1 from __P__.staff where id = me and lunch_float) then return jsonb_build_object('on', false); end if;
  select * into l from __P__.staff_lunch where staff_id = me and day = t order by started_at desc limit 1;
  return jsonb_build_object('on', true, 'started_at', l.started_at, 'ended_at', l.ended_at, 'back_by', l.started_at + interval '1 hour', 'over_min', l.over_min);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411962, 4, 'patch', 'lunch_float:411962', $TPL$create or replace function __P__.staff_lunch(p_code text, p_action text, p_device text default null) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare me uuid := __Q__.my_staff_id(); t date := __Q__.bkk_today(); pt text; c __P__.staff_clock; l __P__.staff_lunch; v_over int; v_name text;
begin
  if me is null then raise exception 'This login is not a staff member.'; end if;
  if not __Q__.feature('lunch_float', false) or not exists (select 1 from __P__.staff where id = me and lunch_float) then raise exception 'You do not have a floating lunch break. Ask your manager.'; end if;
  pt := __Q__.clock_point_for(p_code, me);
  select * into l from __P__.staff_lunch where staff_id = me and day = t order by started_at desc limit 1 for update;
  if p_action = 'start' then
    if l.id is not null then raise exception 'You have had your lunch break today.'; end if;
    select * into c from __P__.staff_clock where staff_id = me and kind = 'shift' and not voided and out_at is null and day >= t - 1 order by in_at desc limit 1 for update;
    if c.id is null then raise exception 'Clock in first, then start your lunch break.'; end if;
    update __P__.staff_clock set out_at = now(), out_device = left(p_device, 64) where id = c.id;
    insert into __P__.staff_lunch (staff_id, day) values (me, t) returning * into l;
    return jsonb_build_object('action', 'lunch', 'back_by', l.started_at + interval '1 hour');
  elsif p_action = 'end' then
    if l.id is null or l.ended_at is not null then raise exception 'You are not on your lunch break.'; end if;
    v_over := greatest(0, floor(extract(epoch from (now() - l.started_at)) / 60)::int - 60);
    update __P__.staff_lunch set ended_at = now(), over_min = v_over where id = l.id;
    insert into __P__.staff_clock (staff_id, kind, ref_id, day, in_at, in_device, point) values (me, 'shift', null, t, now(), left(p_device, 64), pt);
    if v_over > 0 then
      select name into v_name from __P__.staff where id = me;
      insert into __P__.notices (kind, title, detail) values ('lunch', 'Late back from lunch: ' || coalesce(v_name, 'a team member'),
        coalesce(v_name, 'They') || ' took ' || (60 + v_over) || ' minutes for lunch, ' || v_over || ' more than the 1 hour.');
    end if;
    return jsonb_build_object('action', 'back', 'over_min', v_over);
  end if;
  raise exception 'Start or end your lunch break.';
end $f$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'lunch_float:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
