-- Days in week order in the welcome email class list (Mon, Tue, Wed, not Mon, Thu, Tue). For databases that already have welcome_classes.sql.
do $p$
declare s text; f regprocedure := to_regprocedure('private.pkg_welcome_text(uuid)');
  a text := $a$string_agg(distinct (array['Mon','Tue','Wed','Thu','Fri'])[c.day], ', ') dl$a$;
  b text := $b$(select string_agg((array['Mon','Tue','Wed','Thu','Fri'])[d], ', ' order by d) from unnest(array_agg(distinct c.day)) d) dl$b$;
begin
  if f is null then return; end if;
  s := pg_get_functiondef(f);
  if position(a in s) = 0 then raise notice 'nothing to change'; return; end if;
  execute replace(s, a, b);
end $p$;
