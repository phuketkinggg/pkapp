-- Delete a course (managers). Only a course nobody has (no one bought it or was given it): a course people have
-- is set to Draft instead, so it leaves the website but stays open for them.
create or replace function public.course_delete(p_course uuid) returns void language plpgsql security definer set search_path to '' as $f$
begin
  if not exists (select 1 from public.staff s where s.user_id = auth.uid() and s.active and s.role = 'manager') then raise exception 'Only a manager can delete a course.'; end if;
  if exists (select 1 from public.course_access a where a.course_id = p_course) then
    raise exception 'People already have this course, so it cannot be deleted. Set it to Draft instead: it leaves the website and stays open for them.'; end if;
  delete from public.course_progress pr using public.course_lessons l where l.id = pr.lesson_id and l.course_id = p_course;
  delete from public.course_lessons where course_id = p_course;
  delete from public.courses where id = p_course;
end $f$;
revoke all on function public.course_delete(uuid) from public, anon;
grant execute on function public.course_delete(uuid) to authenticated;
