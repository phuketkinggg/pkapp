-- Rentals with a room booking (feature rentals_web): a room extra of the kind "rental" lets the guest pick a vehicle on the booking page,
-- from the ones free for their stay. The bike is booked in Rentals for the stay (check in to the day before check out), the rent is paid
-- with the room booking (so the rental itself is 0 THB, with a note), and the deposit is paid at pick up. If the room booking is cancelled
-- or its hold runs out, the bike is freed. Needs rentals.sql; where it is missing this file skips cleanly.
do $p$
begin
  if to_regclass('public.rentals') is null or to_regclass('public.stays') is null then raise notice 'no rentals here, skipped'; return; end if;
  alter table public.rentals add column if not exists stay_id uuid references public.stays(id) on delete cascade;
  create index if not exists rentals_stay on public.rentals (stay_id) where stay_id is not null;

  execute $f$
create or replace function public.rental_stay_book(p_stay uuid, p_item uuid, p_from date, p_to date, p_price int) returns uuid language plpgsql security definer set search_path = '' as $q$
declare s public.stays; it public.rental_items; rid uuid;
begin
  select * into s from public.stays where id = p_stay;
  select * into it from public.rental_items where id = p_item and active;
  if s.id is null or it.id is null then raise exception 'That vehicle cannot be booked.'; end if;
  -- the guest came back to the same booking: the earlier pick is replaced
  update public.rentals set status = 'cancelled' where stay_id = p_stay and status = 'booked';
  begin
    insert into public.rentals (item_id, customer_id, starts_on, ends_on, price_thb, deposit_thb, notes, web, stay_id)
      values (it.id, s.customer_id, p_from, greatest(p_from, p_to), 0, it.deposit_thb,
        'Booked with the room. ' || to_char(coalesce(p_price, 0), 'FM999,999,990') || ' THB is paid with the room booking. Deposit at pick up.', true, p_stay)
      returning id into rid;
  exception when raise_exception then raise exception 'Sorry, that vehicle was just booked for some of those days. Choose another one.'; end;
  return rid;
end $q$;
$f$;
  revoke all on function public.rental_stay_book(uuid, uuid, date, date, int) from public, anon, authenticated;
  grant execute on function public.rental_stay_book(uuid, uuid, date, date, int) to service_role;

  -- a cancelled room booking frees its vehicle
  execute $f$
create or replace function private.rental_stay_cancel() returns trigger language plpgsql security definer set search_path = '' as $q$
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    update public.rentals set status = 'cancelled' where stay_id = new.id and status = 'booked';
  end if;
  return new;
end $q$;
$f$;
  drop trigger if exists rental_stay_cancel on public.stays;
  create trigger rental_stay_cancel after update of status on public.stays for each row execute function private.rental_stay_cancel();
end $p$;
notify pgrst, 'reload schema';
