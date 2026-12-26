insert into mf.template (ord, phase, kind, name, sql) values (410701, 4, 'patch', 'course_delete:410701', $TPL$create or replace function __P__.course_delete(p_course uuid) returns void language plpgsql security definer set search_path to '' as $f$
begin
  if not exists (select 1 from __P__.staff s where s.user_id = auth.uid() and s.active and s.role = 'manager') then raise exception 'Only a manager can delete a course.'; end if;
  if exists (select 1 from __P__.course_access a where a.course_id = p_course) then
    raise exception 'People already have this course, so it cannot be deleted. Set it to Draft instead: it leaves the website and stays open for them.'; end if;
  delete from __P__.course_progress pr using __P__.course_lessons l where l.id = pr.lesson_id and l.course_id = p_course;
  delete from __P__.course_lessons where course_id = p_course;
  delete from __P__.courses where id = p_course;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1203001, 11, 'patch', 'course_delete:1203001', $TPL$revoke all on function __P__.course_delete(uuid) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1203002, 11, 'patch', 'course_delete:1203002', $TPL$grant execute on function __P__.course_delete(uuid) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'course_delete:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
