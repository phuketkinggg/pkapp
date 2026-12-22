-- Rentals by the hour: a rental can have a pick up time and a drop off time.
-- With both times, the price is worked out from the hours: at least 1 day, then each extra hour is that share of the day price
-- (pro rata, to the nearest 10), never more than one more whole day. 12:00 on the 22nd to 12:00 on the 23rd is 1 day, not 2.
-- Without times (old rentals, website orders) it stays by whole days, the last day included.
-- Feature switch: rental_hours (on by default).

alter table public.rentals add column if not exists start_time time;
alter table public.rentals add column if not exists end_time time;

-- the price for a number of whole days: days, weeks and months, the cheapest way (the old rental_price)
create or replace function private.rental_days_price(p_item uuid, p_days int)
returns integer language plpgsql stable security definer set search_path = '' as $$
declare it public.rental_items; n int := greatest(p_days, 1); best int; r int; d int;
begin
  select * into it from public.rental_items where id = p_item;
  if it.id is null then return 0; end if;
  best := n * it.price_day;
  if it.price_week is not null then best := least(best, (n / 7) * it.price_week + least((n % 7) * it.price_day, it.price_week)); end if;
  if it.price_month is not null then
    d := n % 30; r := d * it.price_day;
    if it.price_week is not null then r := least(r, (d / 7) * it.price_week + least((d % 7) * it.price_day, it.price_week)); end if;
    best := least(best, (n / 30) * it.price_month + least(r, it.price_month));
  end if;
  return best;
end $$;
revoke all on function private.rental_days_price(uuid, int) from public, anon, authenticated;

drop function if exists public.rental_price(uuid, date, date);
create or replace function public.rental_price(p_item uuid, p_from date, p_to date, p_from_time time default null, p_to_time time default null)
returns integer language plpgsql stable security definer set search_path = '' as $$
declare hrs numeric; d int; extra int; pday int;
begin
  if p_from_time is null or p_to_time is null or not private.feature('rental_hours', true) then
    return private.rental_days_price(p_item, p_to - p_from + 1);
  end if;
  hrs := extract(epoch from ((p_to + p_to_time) - (p_from + p_from_time))) / 3600.0;
  if hrs <= 24 then return private.rental_days_price(p_item, 1); end if;
  d := floor(hrs / 24)::int;
  select price_day into pday from public.rental_items where id = p_item;
  extra := (round(coalesce(pday, 0) * (hrs - d * 24) / 24.0 / 10) * 10)::int;  -- to the nearest 10
  return least(private.rental_days_price(p_item, d) + extra, private.rental_days_price(p_item, d + 1));
end $$;
revoke all on function public.rental_price(uuid, date, date, time, time) from public, anon;
grant execute on function public.rental_price(uuid, date, date, time, time) to authenticated, service_role;
grant select (start_time, end_time) on public.rentals to authenticated;
