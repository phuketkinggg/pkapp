-- Handover photos for rentals (feature rental_photos, needs rentals).
-- At hand over the staff take the same set of photos of the vehicle (front, both sides, back, seat, dashboard with fuel and km),
-- plus the renter's passport and licence. At return they take the same set again, and the app shows them side by side.
-- Photos live in the private storage bucket "rentals" under <rental id>/out/..., <rental id>/back/... and <rental id>/id/...
-- Staff who work with rentals can add and see them; nobody can change or remove them from the app, so the record holds.
-- rentals.photos_out and rentals.photos_back: {"front":"<path>", "left":"<path>", ...}; rentals.id_photos: {"passport":"<path>","licence":"<path>"}

alter table public.rentals add column if not exists photos_out jsonb;
alter table public.rentals add column if not exists photos_back jsonb;
alter table public.rentals add column if not exists id_photos jsonb;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('rentals', 'rentals', false, 10485760, array['image/jpeg','image/png','image/webp','image/heic','image/heif'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- a path must start with the id of a real rental and stay inside its folder
create or replace function private.rental_path_ok(p_path text) returns boolean language sql stable security definer set search_path = '' as $f$
  select p_path ~ '^[0-9a-f-]{36}/(out|back|id)/[a-z0-9_.-]+$'
    and exists (select 1 from public.rentals r where r.id::text = split_part(p_path, '/', 1))
$f$;

drop policy if exists rental_photos_read on storage.objects;
create policy rental_photos_read on storage.objects for select to authenticated
  using (bucket_id = 'rentals' and private.rental_staff());
drop policy if exists rental_photos_add on storage.objects;
create policy rental_photos_add on storage.objects for insert to authenticated
  with check (bucket_id = 'rentals' and private.rental_staff() and private.rental_path_ok(name));
-- no update or delete policy: photos cannot be changed or removed from the app

grant execute on function private.rental_path_ok(text) to authenticated;

-- once a photo is on a rental it stays: new photos can be added, but one already there cannot be swapped or taken off
create or replace function private.rental_photos_keep() returns trigger language plpgsql security definer set search_path = '' as $f$
declare k text; col text;
begin
  foreach col in array array['photos_out','photos_back','id_photos'] loop
    if (to_jsonb(old)->col) is not null and jsonb_typeof(to_jsonb(old)->col) = 'object' then
      for k in select jsonb_object_keys(to_jsonb(old)->col) loop
        if (to_jsonb(new)->col->>k) is distinct from (to_jsonb(old)->col->>k) then
          raise exception 'Handover photos cannot be changed once they are taken.';
        end if;
      end loop;
    end if;
  end loop;
  return new;
end $f$;
drop trigger if exists rentals_photos_keep on public.rentals;
create trigger rentals_photos_keep before update of photos_out, photos_back, id_photos on public.rentals
  for each row execute function private.rental_photos_keep();
