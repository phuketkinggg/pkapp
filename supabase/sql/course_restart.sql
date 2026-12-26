-- Start a course again from the beginning (feature course_restart, on unless switched off).
-- The customer taps Start again: their done marks for that course are cleared, and lessons that open by day
-- open again from today (private.course_started uses the latest restart).

create table if not exists public.course_restarts (
  course_id uuid not null, customer_id uuid not null, started_at timestamptz not null default now(), primary key (course_id, customer_id));
alter table public.course_restarts enable row level security;

-- course_started: the latest restart wins; skipped where a database has another version
do $$ declare d text; begin
  select pg_get_functiondef('private.course_started(uuid,uuid)'::regprocedure) into d;
  if position('course_restarts' in d) = 0 then
    if position('select coalesce(' in d) > 0 then
      d := replace(d, 'select coalesce(', 'select coalesce(
    (select r.started_at from public.course_restarts r where r.course_id = p_course and r.customer_id = p_customer),');
      execute d;
    else raise notice 'course_started is another version here, skipped'; end if;
  end if;
exception when undefined_function then raise notice 'no course_started here, skipped';
end $$;

create or replace function public.course_restart(p_course uuid) returns void language plpgsql security definer set search_path to '' as $f$
declare cid uuid := private.customer_id();
begin
  if cid is null then raise exception 'Sign in first.'; end if;
  if not private.course_open(p_course, cid) then raise exception 'That course is locked.'; end if;
  delete from public.course_progress pr using public.course_lessons l where l.id = pr.lesson_id and l.course_id = p_course and pr.customer_id = cid;
  insert into public.course_restarts (course_id, customer_id, started_at) values (p_course, cid, now())
    on conflict (course_id, customer_id) do update set started_at = excluded.started_at;
end $f$;
revoke all on function public.course_restart(uuid) from public, anon;
grant execute on function public.course_restart(uuid) to authenticated;
