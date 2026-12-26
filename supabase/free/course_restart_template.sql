insert into mf.template (ord, phase, kind, name, sql) values (310401, 3, 'patch', 'course_restart:310401', $TPL$create table if not exists __P__.course_restarts (
  course_id uuid not null, customer_id uuid not null, started_at timestamptz not null default now(), primary key (course_id, customer_id));$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (310402, 3, 'patch', 'course_restart:310402', $TPL$alter table __P__.course_restarts enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1009601, 10, 'patch', 'course_restart:1009601', $TPL$do $$ declare d text; begin
  select pg_get_functiondef('__Q__.course_started(uuid,uuid)'::regprocedure) into d;
  if position('course_restarts' in d) = 0 then
    if position('select coalesce(' in d) > 0 then
      d := replace(d, 'select coalesce(', 'select coalesce(
    (select r.started_at from __P__.course_restarts r where r.course_id = p_course and r.customer_id = p_customer),');
      execute d;
    else raise notice 'course_started is another version here, skipped'; end if;
  end if;
exception when undefined_function then raise notice 'no course_started here, skipped';
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410501, 4, 'patch', 'course_restart:410501', $TPL$create or replace function __P__.course_restart(p_course uuid) returns void language plpgsql security definer set search_path to '' as $f$
declare cid uuid := __Q__.customer_id();
begin
  if cid is null then raise exception 'Sign in first.'; end if;
  if not __Q__.course_open(p_course, cid) then raise exception 'That course is locked.'; end if;
  delete from __P__.course_progress pr using __P__.course_lessons l where l.id = pr.lesson_id and l.course_id = p_course and pr.customer_id = cid;
  insert into __P__.course_restarts (course_id, customer_id, started_at) values (p_course, cid, now())
    on conflict (course_id, customer_id) do update set started_at = excluded.started_at;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202801, 11, 'patch', 'course_restart:1202801', $TPL$revoke all on function __P__.course_restart(uuid) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202802, 11, 'patch', 'course_restart:1202802', $TPL$grant execute on function __P__.course_restart(uuid) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'course_restart:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
