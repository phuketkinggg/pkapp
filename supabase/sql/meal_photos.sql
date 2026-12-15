-- Meal plan photos: the people allowed to edit the meal plans menu (private.mp_staff)
-- can upload dish and cafe photos (storage bucket promos, folder meals/) and change the
-- meal plans website settings (app_settings key meal_delivery), not only managers.
do $$
begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'app_settings' and policyname = 'settings_meals_read') then
    create policy settings_meals_read on public.app_settings for select to authenticated
      using (key = 'meal_delivery' and (select private.mp_desk()));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'app_settings' and policyname = 'settings_meals_update') then
    create policy settings_meals_update on public.app_settings for update to authenticated
      using (key = 'meal_delivery' and (select private.mp_staff()))
      with check (key = 'meal_delivery' and (select private.mp_staff()));
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'app_settings' and policyname = 'settings_meals_insert') then
    create policy settings_meals_insert on public.app_settings for insert to authenticated
      with check (key = 'meal_delivery' and (select private.mp_staff()));
  end if;
end $$;

do $$
begin
  if exists (select 1 from storage.buckets where id = 'promos')
     and not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'promos meals upload') then
    create policy "promos meals upload" on storage.objects for insert to authenticated
      with check (bucket_id = 'promos' and name like 'meals/%' and (select private.mp_staff()));
  end if;
end $$;
