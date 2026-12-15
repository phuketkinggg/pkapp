insert into mf.template (ord, phase, kind, name, sql) values (1008001, 10, 'patch', 'meal_photos:1008001', $TPL$do $$
begin
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'app_settings' and policyname = 'settings_meals_read') then
    create policy settings_meals_read on __P__.app_settings for select to authenticated
      using (key = 'meal_delivery' and (select __Q__.mp_desk()));
  end if;
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'app_settings' and policyname = 'settings_meals_update') then
    create policy settings_meals_update on __P__.app_settings for update to authenticated
      using (key = 'meal_delivery' and (select __Q__.mp_staff()))
      with check (key = 'meal_delivery' and (select __Q__.mp_staff()));
  end if;
  if not exists (select 1 from pg_policies where schemaname = '__P__' and tablename = 'app_settings' and policyname = 'settings_meals_insert') then
    create policy settings_meals_insert on __P__.app_settings for insert to authenticated
      with check (key = 'meal_delivery' and (select __Q__.mp_staff()));
  end if;
end $$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'meal_photos:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
