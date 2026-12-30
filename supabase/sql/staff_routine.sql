-- Daily jobs for the team (feature staff_routine): a manager sets the jobs (what, what time, which days, who),
-- each team member sees today's jobs on their home screen and ticks them off. A lead (staff.routine_lead) sees and
-- can tick everyone's jobs. The manager sees the week: done (with the time) or missed, per job and day.
-- A job with nobody set is for everyone on the routine. Titles can be given in Thai and Burmese too.

create table if not exists public.routine_tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(title) <= 200),
  title_th text check (length(title_th) <= 200),
  title_my text check (length(title_my) <= 300),
  at_time time,
  staff_id uuid references public.staff(id) on delete set null,
  days int[] not null default '{0,1,2,3,4,5,6}',
  sort int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now());

create table if not exists public.routine_done (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.routine_tasks(id) on delete cascade,
  day date not null,
  done_by uuid references public.staff(id) on delete set null,
  done_at timestamptz not null default now(),
  unique (task_id, day));

alter table public.routine_tasks enable row level security;
alter table public.routine_done enable row level security;
revoke all on public.routine_tasks from anon, authenticated;
revoke all on public.routine_done from anon, authenticated;

alter table public.staff add column if not exists routine_lead boolean not null default false;
do $g$ begin
  if exists (select 1 from information_schema.column_privileges where table_schema = 'public' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'SELECT') then
    grant select (routine_lead) on public.staff to authenticated;
  end if;
  if exists (select 1 from information_schema.column_privileges where table_schema = 'public' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'UPDATE') then
    grant update (routine_lead) on public.staff to authenticated;
  end if;
end $g$;

-- who is asking: their staff id, role and whether they lead the routine
create or replace function private.rt_me() returns table (id uuid, role text, lead boolean) language sql stable security definer set search_path to '' as $f$
  select s.id, s.role, coalesce(s.routine_lead, false) from public.staff s where s.user_id = (select auth.uid()) and s.active limit 1
$f$;
revoke all on function private.rt_me() from public, anon, authenticated;

-- today's jobs for the person asking (all of them for a manager, admin or lead)
create or replace function public.routine_today() returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare m record; d date := (now() at time zone private.tz())::date; wd int := extract(isodow from (now() at time zone private.tz()))::int - 1; boss boolean;
begin
  if not private.feature('staff_routine', false) then return null; end if;
  select * into m from private.rt_me();
  if m.id is null then return null; end if;
  boss := m.role in ('manager','admin') or m.lead;
  return jsonb_build_object('day', d, 'lead', boss, 'me', m.id,
    'tasks', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'title_th', t.title_th, 'title_my', t.title_my,
        'time', to_char(t.at_time, 'HH24:MI'), 'staff_id', t.staff_id, 'staff', s.name,
        'done_at', to_char(r.done_at at time zone private.tz(), 'HH24:MI'), 'done_by', b.name) order by t.at_time nulls last, t.sort, t.title)
      from public.routine_tasks t left join public.staff s on s.id = t.staff_id
      left join public.routine_done r on r.task_id = t.id and r.day = d left join public.staff b on b.id = r.done_by
      where t.active and wd = any (t.days) and (boss or t.staff_id is null or t.staff_id = m.id)), '[]'::jsonb));
end $f$;
grant execute on function public.routine_today() to authenticated;

-- tick a job done today, or untick it
create or replace function public.routine_tick(p_task uuid, p_done boolean) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare m record; t public.routine_tasks; d date := (now() at time zone private.tz())::date;
begin
  if not private.feature('staff_routine', false) then raise exception 'Daily jobs are turned off.'; end if;
  select * into m from private.rt_me();
  if m.id is null then raise exception 'Please sign in.'; end if;
  select * into t from public.routine_tasks where id = p_task and active;
  if t.id is null then raise exception 'That job is not on the list any more.'; end if;
  if not (m.role in ('manager','admin') or m.lead or t.staff_id is null or t.staff_id = m.id) then raise exception 'This job is for someone else.'; end if;
  if p_done then
    insert into public.routine_done (task_id, day, done_by) values (t.id, d, m.id) on conflict (task_id, day) do nothing;
  else
    delete from public.routine_done where task_id = t.id and day = d;
  end if;
  return public.routine_today();
end $f$;
grant execute on function public.routine_today() to authenticated;
grant execute on function public.routine_tick(uuid, boolean) to authenticated;

-- the manager's view: every job, and the week from p_from (done with the time, or not)
create or replace function public.routine_week(p_from date) returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare m record; f date := coalesce(p_from, (now() at time zone private.tz())::date - 6);
begin
  select * into m from private.rt_me();
  if m.id is null or not (m.role in ('manager','admin') or m.lead) then raise exception 'Only a manager can see this.'; end if;
  return jsonb_build_object('from', f, 'today', (now() at time zone private.tz())::date,
    'tasks', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'title_th', t.title_th, 'title_my', t.title_my,
        'time', to_char(t.at_time, 'HH24:MI'), 'staff_id', t.staff_id, 'staff', s.name, 'days', to_jsonb(t.days), 'sort', t.sort,
        'done', coalesce((select jsonb_object_agg(r.day::text, to_char(r.done_at at time zone private.tz(), 'HH24:MI') || coalesce(' ' || b.name, ''))
          from public.routine_done r left join public.staff b on b.id = r.done_by where r.task_id = t.id and r.day between f and f + 6), '{}'::jsonb))
      order by t.at_time nulls last, t.sort, t.title)
      from public.routine_tasks t left join public.staff s on s.id = t.staff_id where t.active), '[]'::jsonb));
end $f$;
grant execute on function public.routine_week(date) to authenticated;

-- add or change a job: {id?, title, title_th, title_my, time, staff_id, days, sort}
create or replace function public.routine_save(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $f$
declare m record; v_id uuid := nullif(p->>'id', '')::uuid; v_days int[];
begin
  select * into m from private.rt_me();
  if m.id is null or m.role not in ('manager','admin') then raise exception 'Only a manager can change the daily jobs.'; end if;
  if coalesce(btrim(p->>'title'), '') = '' then raise exception 'Write what the job is.'; end if;
  v_days := coalesce((select array_agg(distinct x::int order by x::int) from jsonb_array_elements_text(coalesce(p->'days', '[]'::jsonb)) x where x ~ '^[0-6]$'), '{}');
  if cardinality(v_days) = 0 then raise exception 'Tick at least one day.'; end if;
  if v_id is null then
    insert into public.routine_tasks (title, title_th, title_my, at_time, staff_id, days, sort)
      values (btrim(p->>'title'), nullif(btrim(p->>'title_th'), ''), nullif(btrim(p->>'title_my'), ''), nullif(p->>'time', '')::time,
        nullif(p->>'staff_id', '')::uuid, v_days, coalesce((p->>'sort')::int, 0)) returning id into v_id;
  else
    update public.routine_tasks set title = btrim(p->>'title'), title_th = nullif(btrim(p->>'title_th'), ''), title_my = nullif(btrim(p->>'title_my'), ''),
      at_time = nullif(p->>'time', '')::time, staff_id = nullif(p->>'staff_id', '')::uuid, days = v_days, sort = coalesce((p->>'sort')::int, sort)
      where id = v_id;
  end if;
  return v_id;
end $f$;
grant execute on function public.routine_save(jsonb) to authenticated;

create or replace function public.routine_remove(p_id uuid) returns void language plpgsql security definer set search_path to '' as $f$
declare m record;
begin
  select * into m from private.rt_me();
  if m.id is null or m.role not in ('manager','admin') then raise exception 'Only a manager can change the daily jobs.'; end if;
  update public.routine_tasks set active = false where id = p_id;
end $f$;
grant execute on function public.routine_remove(uuid) to authenticated;

notify pgrst, 'reload schema';
