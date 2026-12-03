delete from mf.template where name like 'stay_pass_covers:%';
insert into mf.template (ord, phase, kind, name, sql) values (407401, 4, 'patch', 'stay_pass_covers:407401', $TPL$create or replace function __Q__.stay_pass_covers() returns text[] language sql stable security definer set search_path = '' as $f$
  select coalesce((select array(select jsonb_array_elements_text(value::jsonb)) from __P__.app_settings where key = 'stay_pass_covers'
                   and jsonb_typeof(value::jsonb) = 'array' and jsonb_array_length(value::jsonb) > 0), array['Muay Thai'])
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006101, 10, 'patch', 'stay_pass_covers:1006101', $TPL$do $p$
declare d text; n text;
begin
  if to_regprocedure('__Q__.stay_training_sync()') is null then raise notice 'no stay training here, skipped'; return; end if;
  d := pg_get_functiondef('__Q__.stay_training_sync()'::regprocedure);
  if position('stay_pass_covers' in d) > 0 then raise notice 'already done'; else
    n := replace(d, 'new.check_in, array[''Muay Thai''], new.check_in, new.check_out, new.id);', 'new.check_in, __Q__.stay_pass_covers(), new.check_in, new.check_out, new.id);');
    n := replace(n, 'update __P__.purchases set cancelled = not on_, starts_on = new.check_in,', 'update __P__.purchases set cancelled = not on_, covers = __Q__.stay_pass_covers(), starts_on = new.check_in,');
    if n = d or position('covers = __Q__.stay_pass_covers()' in n) = 0 then raise notice 'stay_training_sync is a different version, skipped'; else execute n; end if;
  end if;
  -- the booking email names what is included
  if to_regprocedure('__P__.stay_email_data(uuid)') is not null then
    d := pg_get_functiondef('__P__.stay_email_data(uuid)'::regprocedure);
    if position('stay_pass_covers' in d) = 0 then
      n := replace(d, '''what'',''Unlimited group Muay Thai for 1 person''',
        '''what'',case when ''Fitness zone'' = any(__Q__.stay_pass_covers()) then ''Unlimited group Muay Thai and the Fitness Zone for 1 person'' else ''Unlimited group Muay Thai for 1 person'' end');
      if n <> d then execute n; else raise notice 'stay_email_data is a different version, skipped'; end if;
    end if;
  end if;
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (407402, 4, 'patch', 'stay_pass_covers:407402', $TPL$create or replace function __Q__.stay_pass_covers_apply() returns trigger language plpgsql security definer set search_path = '' as $f$
begin
  if new.key = 'stay_pass_covers' then
    update __P__.purchases k set covers = __Q__.stay_pass_covers()
    from __P__.stays s where k.stay_id = s.id and k.package_name = 'Stay: group Muay Thai included' and not coalesce(k.cancelled, false)
      and s.check_out >= __Q__.bkk_today() and s.status <> 'cancelled';
  end if;
  return new;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (905201, 9, 'patch', 'stay_pass_covers:905201', $TPL$drop trigger if exists stay_pass_covers_apply on __P__.app_settings;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (905202, 9, 'patch', 'stay_pass_covers:905202', $TPL$create trigger stay_pass_covers_apply after insert or update of value on __P__.app_settings for each row execute function __Q__.stay_pass_covers_apply();$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'stay_pass_covers:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
