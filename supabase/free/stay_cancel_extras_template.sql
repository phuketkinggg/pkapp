delete from mf.template where name like 'stay_cancel_extras:%';
insert into mf.template (ord, phase, kind, name, sql) values (407801, 4, 'patch', 'stay_cancel_extras:407801', $TPL$create or replace function __Q__.stay_cancel_extras() returns trigger
language plpgsql security definer set search_path = '' as $f$
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    update __P__.purchases set cancelled = true
      where for_stay = new.id and not coalesce(cancelled, false) and coalesce(ordered_in_app, false) and coalesce(paid_thb, 0) = 0;
  end if;
  return new;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (905601, 9, 'patch', 'stay_cancel_extras:905601', $TPL$do $p$
declare s text; f regprocedure;
begin
  if to_regclass('__P__.stays') is null or not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'purchases' and column_name = 'for_stay') then
    raise notice 'no stays or for_stay here, skipped'; return;
  end if;
  execute 'drop trigger if exists stay_cancel_extras on __P__.stays';
  execute 'create trigger stay_cancel_extras after update of status on __P__.stays for each row execute function __Q__.stay_cancel_extras()';

  -- extras left behind by bookings that were already cancelled
  update __P__.purchases p set cancelled = true from __P__.stays s
    where s.id = p.for_stay and s.status = 'cancelled' and not coalesce(p.cancelled, false) and coalesce(p.ordered_in_app, false) and coalesce(p.paid_thb, 0) = 0;

  -- the receipt: extras of this stay, or (older bookings without a link) bought around the same time and not linked to another stay
  f := to_regprocedure('__P__.stay_email_data(uuid)');
  if f is not null then
    s := pg_get_functiondef(f);
    if position('p.for_stay=st.id' in s) = 0 then
      if position('(p.stay_id=st.id or (p.created_at >= st.created_at - interval ''1 day''' in s) = 0 then raise notice 'stay_email_data is a different version, skipped';
      else
        execute replace(s, '(p.stay_id=st.id or (p.created_at >= st.created_at - interval ''1 day''', '(p.stay_id=st.id or p.for_stay=st.id or (p.for_stay is null and p.created_at >= st.created_at - interval ''1 day''');
        if position('p.for_stay=st.id' in pg_get_functiondef(f)) = 0 then raise exception 'stay_email_data patch did not apply'; end if;
      end if;
    end if;
  end if;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'stay_cancel_extras:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
