insert into mf.template (ord, phase, kind, name, sql) values (311982, 3, 'patch', 'staff_routine:311982', $TPL$create table if not exists __P__.routine_tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(title) <= 200),
  title_th text check (length(title_th) <= 200),
  title_my text check (length(title_my) <= 300),
  at_time time,
  staff_id uuid references __P__.staff(id) on delete set null,
  days int[] not null default '{0,1,2,3,4,5,6}',
  sort int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (311983, 3, 'patch', 'staff_routine:311983', $TPL$create table if not exists __P__.routine_done (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references __P__.routine_tasks(id) on delete cascade,
  day date not null,
  done_by uuid references __P__.staff(id) on delete set null,
  done_at timestamptz not null default now(),
  unique (task_id, day));$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (311984, 3, 'patch', 'staff_routine:311984', $TPL$alter table __P__.routine_tasks enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (311985, 3, 'patch', 'staff_routine:311985', $TPL$alter table __P__.routine_done enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204222, 11, 'patch', 'staff_routine:1204222', $TPL$revoke all on __P__.routine_tasks from anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204223, 11, 'patch', 'staff_routine:1204223', $TPL$revoke all on __P__.routine_done from anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (311986, 3, 'patch', 'staff_routine:311986', $TPL$alter table __P__.staff add column if not exists routine_lead boolean not null default false;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010982, 10, 'patch', 'staff_routine:1010982', $TPL$do $g$ begin
  if exists (select 1 from information_schema.column_privileges where table_schema = '__P__' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'SELECT') then
    grant select (routine_lead) on __P__.staff to authenticated;
  end if;
  if exists (select 1 from information_schema.column_privileges where table_schema = '__P__' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'UPDATE') then
    grant update (routine_lead) on __P__.staff to authenticated;
  end if;
end $g$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411982, 4, 'patch', 'staff_routine:411982', $TPL$create or replace function __Q__.rt_me() returns table (id uuid, role text, lead boolean) language sql stable security definer set search_path to '' as $f$
  select s.id, s.role, coalesce(s.routine_lead, false) from __P__.staff s where s.user_id = (select auth.uid()) and s.active limit 1
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204224, 11, 'patch', 'staff_routine:1204224', $TPL$revoke all on function __Q__.rt_me() from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411983, 4, 'patch', 'staff_routine:411983', $TPL$create or replace function __P__.routine_today() returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare m record; d date := (now() at time zone __Q__.tz())::date; wd int := extract(isodow from (now() at time zone __Q__.tz()))::int - 1; boss boolean;
begin
  if not __Q__.feature('staff_routine', false) then return null; end if;
  select * into m from __Q__.rt_me();
  if m.id is null then return null; end if;
  boss := m.role in ('manager','admin') or m.lead;
  return jsonb_build_object('day', d, 'lead', boss, 'me', m.id,
    'tasks', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'title_th', t.title_th, 'title_my', t.title_my,
        'time', to_char(t.at_time, 'HH24:MI'), 'staff_id', t.staff_id, 'staff', s.name,
        'done_at', to_char(r.done_at at time zone __Q__.tz(), 'HH24:MI'), 'done_by', b.name) order by t.at_time nulls last, t.sort, t.title)
      from __P__.routine_tasks t left join __P__.staff s on s.id = t.staff_id
      left join __P__.routine_done r on r.task_id = t.id and r.day = d left join __P__.staff b on b.id = r.done_by
      where t.active and wd = any (t.days) and (boss or t.staff_id is null or t.staff_id = m.id)), '[]'::jsonb));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204225, 11, 'patch', 'staff_routine:1204225', $TPL$grant execute on function __P__.routine_today() to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411984, 4, 'patch', 'staff_routine:411984', $TPL$create or replace function __P__.routine_tick(p_task uuid, p_done boolean) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare m record; t __P__.routine_tasks; d date := (now() at time zone __Q__.tz())::date;
begin
  if not __Q__.feature('staff_routine', false) then raise exception 'Daily jobs are turned off.'; end if;
  select * into m from __Q__.rt_me();
  if m.id is null then raise exception 'Please sign in.'; end if;
  select * into t from __P__.routine_tasks where id = p_task and active;
  if t.id is null then raise exception 'That job is not on the list any more.'; end if;
  if not (m.role in ('manager','admin') or m.lead or t.staff_id is null or t.staff_id = m.id) then raise exception 'This job is for someone else.'; end if;
  if p_done then
    insert into __P__.routine_done (task_id, day, done_by) values (t.id, d, m.id) on conflict (task_id, day) do nothing;
  else
    delete from __P__.routine_done where task_id = t.id and day = d;
  end if;
  return __P__.routine_today();
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204226, 11, 'patch', 'staff_routine:1204226', $TPL$grant execute on function __P__.routine_today() to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204227, 11, 'patch', 'staff_routine:1204227', $TPL$grant execute on function __P__.routine_tick(uuid, boolean) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411985, 4, 'patch', 'staff_routine:411985', $TPL$create or replace function __P__.routine_week(p_from date) returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare m record; f date := coalesce(p_from, (now() at time zone __Q__.tz())::date - 6);
begin
  select * into m from __Q__.rt_me();
  if m.id is null or not (m.role in ('manager','admin') or m.lead) then raise exception 'Only a manager can see this.'; end if;
  return jsonb_build_object('from', f, 'today', (now() at time zone __Q__.tz())::date,
    'tasks', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'title_th', t.title_th, 'title_my', t.title_my,
        'time', to_char(t.at_time, 'HH24:MI'), 'staff_id', t.staff_id, 'staff', s.name, 'days', to_jsonb(t.days), 'sort', t.sort,
        'done', coalesce((select jsonb_object_agg(r.day::text, to_char(r.done_at at time zone __Q__.tz(), 'HH24:MI') || coalesce(' ' || b.name, ''))
          from __P__.routine_done r left join __P__.staff b on b.id = r.done_by where r.task_id = t.id and r.day between f and f + 6), '{}'::jsonb))
      order by t.at_time nulls last, t.sort, t.title)
      from __P__.routine_tasks t left join __P__.staff s on s.id = t.staff_id where t.active), '[]'::jsonb));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204228, 11, 'patch', 'staff_routine:1204228', $TPL$grant execute on function __P__.routine_week(date) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411986, 4, 'patch', 'staff_routine:411986', $TPL$create or replace function __P__.routine_save(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $f$
declare m record; v_id uuid := nullif(p->>'id', '')::uuid; v_days int[];
begin
  select * into m from __Q__.rt_me();
  if m.id is null or m.role not in ('manager','admin') then raise exception 'Only a manager can change the daily jobs.'; end if;
  if coalesce(btrim(p->>'title'), '') = '' then raise exception 'Write what the job is.'; end if;
  v_days := coalesce((select array_agg(distinct x::int order by x::int) from jsonb_array_elements_text(coalesce(p->'days', '[]'::jsonb)) x where x ~ '^[0-6]$'), '{}');
  if cardinality(v_days) = 0 then raise exception 'Tick at least one day.'; end if;
  if v_id is null then
    insert into __P__.routine_tasks (title, title_th, title_my, at_time, staff_id, days, sort)
      values (btrim(p->>'title'), nullif(btrim(p->>'title_th'), ''), nullif(btrim(p->>'title_my'), ''), nullif(p->>'time', '')::time,
        nullif(p->>'staff_id', '')::uuid, v_days, coalesce((p->>'sort')::int, 0)) returning id into v_id;
  else
    update __P__.routine_tasks set title = btrim(p->>'title'), title_th = nullif(btrim(p->>'title_th'), ''), title_my = nullif(btrim(p->>'title_my'), ''),
      at_time = nullif(p->>'time', '')::time, staff_id = nullif(p->>'staff_id', '')::uuid, days = v_days, sort = coalesce((p->>'sort')::int, sort)
      where id = v_id;
  end if;
  return v_id;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204229, 11, 'patch', 'staff_routine:1204229', $TPL$grant execute on function __P__.routine_save(jsonb) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411987, 4, 'patch', 'staff_routine:411987', $TPL$create or replace function __P__.routine_remove(p_id uuid) returns void language plpgsql security definer set search_path to '' as $f$
declare m record;
begin
  select * into m from __Q__.rt_me();
  if m.id is null or m.role not in ('manager','admin') then raise exception 'Only a manager can change the daily jobs.'; end if;
  update __P__.routine_tasks set active = false where id = p_id;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204230, 11, 'patch', 'staff_routine:1204230', $TPL$grant execute on function __P__.routine_remove(uuid) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'staff_routine:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
