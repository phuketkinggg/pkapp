-- What the training that comes with a room covers is now a setting: app_settings stay_pass_covers (a list, default ["Muay Thai"]).
-- For example ["Muay Thai","Fitness zone"] lets every guest into group classes and the fitness zone at check in.
-- Changing the setting updates the passes of guests staying now or booked. Skips cleanly where a function is a different version.
create or replace function private.stay_pass_covers() returns text[] language sql stable security definer set search_path = '' as $f$
  select coalesce((select array(select jsonb_array_elements_text(value::jsonb)) from public.app_settings where key = 'stay_pass_covers'
                   and jsonb_typeof(value::jsonb) = 'array' and jsonb_array_length(value::jsonb) > 0), array['Muay Thai'])
$f$;

do $p$
declare d text; n text;
begin
  if to_regprocedure('private.stay_training_sync()') is null then raise notice 'no stay training here, skipped'; return; end if;
  d := pg_get_functiondef('private.stay_training_sync()'::regprocedure);
  if position('stay_pass_covers' in d) > 0 then raise notice 'already done'; else
    n := replace(d, 'new.check_in, array[''Muay Thai''], new.check_in, new.check_out, new.id);', 'new.check_in, private.stay_pass_covers(), new.check_in, new.check_out, new.id);');
    n := replace(n, 'update public.purchases set cancelled = not on_, starts_on = new.check_in,', 'update public.purchases set cancelled = not on_, covers = private.stay_pass_covers(), starts_on = new.check_in,');
    if n = d or position('covers = private.stay_pass_covers()' in n) = 0 then raise notice 'stay_training_sync is a different version, skipped'; else execute n; end if;
  end if;
  -- the booking email names what is included
  if to_regprocedure('public.stay_email_data(uuid)') is not null then
    d := pg_get_functiondef('public.stay_email_data(uuid)'::regprocedure);
    if position('stay_pass_covers' in d) = 0 then
      n := replace(d, '''what'',''Unlimited group Muay Thai for 1 person''',
        '''what'',case when ''Fitness zone'' = any(private.stay_pass_covers()) then ''Unlimited group Muay Thai and the Fitness Zone for 1 person'' else ''Unlimited group Muay Thai for 1 person'' end');
      if n <> d then execute n; else raise notice 'stay_email_data is a different version, skipped'; end if;
    end if;
  end if;
end $p$;

-- when the setting changes, guests staying now or booked get the new pass
create or replace function private.stay_pass_covers_apply() returns trigger language plpgsql security definer set search_path = '' as $f$
begin
  if new.key = 'stay_pass_covers' then
    update public.purchases k set covers = private.stay_pass_covers()
    from public.stays s where k.stay_id = s.id and k.package_name = 'Stay: group Muay Thai included' and not coalesce(k.cancelled, false)
      and s.check_out >= private.bkk_today() and s.status <> 'cancelled';
  end if;
  return new;
end $f$;
drop trigger if exists stay_pass_covers_apply on public.app_settings;
create trigger stay_pass_covers_apply after insert or update of value on public.app_settings for each row execute function private.stay_pass_covers_apply();
