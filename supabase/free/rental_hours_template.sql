insert into mf.template (ord, phase, kind, name, sql) values (310001, 3, 'patch', 'rental_hours:310001', $TPL$alter table __P__.rentals add column if not exists start_time time;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (310002, 3, 'patch', 'rental_hours:310002', $TPL$alter table __P__.rentals add column if not exists end_time time;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410001, 4, 'patch', 'rental_hours:410001', $TPL$create or replace function __Q__.rental_days_price(p_item uuid, p_days int)
returns integer language plpgsql stable security definer set search_path = '' as $$
declare it __P__.rental_items; n int := greatest(p_days, 1); best int; r int; d int;
begin
  select * into it from __P__.rental_items where id = p_item;
  if it.id is null then return 0; end if;
  best := n * it.price_day;
  if it.price_week is not null then best := least(best, (n / 7) * it.price_week + least((n % 7) * it.price_day, it.price_week)); end if;
  if it.price_month is not null then
    d := n % 30; r := d * it.price_day;
    if it.price_week is not null then r := least(r, (d / 7) * it.price_week + least((d % 7) * it.price_day, it.price_week)); end if;
    best := least(best, (n / 30) * it.price_month + least(r, it.price_month));
  end if;
  return best;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202001, 11, 'patch', 'rental_hours:1202001', $TPL$revoke all on function __Q__.rental_days_price(uuid, int) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1009001, 10, 'patch', 'rental_hours:1009001', $TPL$drop function if exists __P__.rental_price(uuid, date, date);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410002, 4, 'patch', 'rental_hours:410002', $TPL$create or replace function __P__.rental_price(p_item uuid, p_from date, p_to date, p_from_time time default null, p_to_time time default null)
returns integer language plpgsql stable security definer set search_path = '' as $$
declare hrs numeric; d int; extra int; pday int;
begin
  if p_from_time is null or p_to_time is null or not __Q__.feature('rental_hours', true) then
    return __Q__.rental_days_price(p_item, p_to - p_from + 1);
  end if;
  hrs := extract(epoch from ((p_to + p_to_time) - (p_from + p_from_time))) / 3600.0;
  if hrs <= 24 then return __Q__.rental_days_price(p_item, 1); end if;
  d := floor(hrs / 24)::int;
  select price_day into pday from __P__.rental_items where id = p_item;
  extra := (round(coalesce(pday, 0) * (hrs - d * 24) / 24.0 / 10) * 10)::int;  -- to the nearest 10
  return least(__Q__.rental_days_price(p_item, d) + extra, __Q__.rental_days_price(p_item, d + 1));
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202002, 11, 'patch', 'rental_hours:1202002', $TPL$revoke all on function __P__.rental_price(uuid, date, date, time, time) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202003, 11, 'patch', 'rental_hours:1202003', $TPL$grant execute on function __P__.rental_price(uuid, date, date, time, time) to authenticated, service_role;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202004, 11, 'patch', 'rental_hours:1202004', $TPL$grant select (start_time, end_time) on __P__.rentals to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'rental_hours:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
