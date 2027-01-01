-- Security tidy (Supabase security advisor, 1 Jan 2027): pin the search path of small private helpers,
-- and make staff-only functions callable only by signed-in users.
do $x$ declare r record; begin
  for r in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='private' and p.proname in ('audit_skip','dref','url_ok','digits','group_label','push_kind','push_kinds_ok','gyg_err')
      and not exists (select 1 from unnest(coalesce(p.proconfig,'{}')) c where c like 'search_path=%') loop
    execute format('alter function %s set search_path = public, pg_catalog', r.sig);
  end loop;
  for r in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in ('routine_remove','routine_save','routine_tick','routine_today','routine_week','staff_lunch','staff_lunch_today','stay_request_decide','stay_requests_list') loop
    execute format('revoke execute on function %s from anon, public', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;
end $x$;
