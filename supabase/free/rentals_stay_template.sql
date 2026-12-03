delete from mf.template where name like 'rentals_stay:%';
insert into mf.template (ord, phase, kind, name, sql) values (905301, 9, 'patch', 'rentals_stay:905301', $TPL$do $p$
begin
  if to_regclass('__P__.rentals') is null or to_regclass('__P__.stays') is null then raise notice 'no rentals here, skipped'; return; end if;
  alter table __P__.rentals add column if not exists stay_id uuid references __P__.stays(id) on delete cascade;
  create index if not exists rentals_stay on __P__.rentals (stay_id) where stay_id is not null;

  execute $f$
create or replace function __P__.rental_stay_book(p_stay uuid, p_item uuid, p_from date, p_to date, p_price int) returns uuid language plpgsql security definer set search_path = '' as $q$
declare s __P__.stays; it __P__.rental_items; rid uuid;
begin
  select * into s from __P__.stays where id = p_stay;
  select * into it from __P__.rental_items where id = p_item and active;
  if s.id is null or it.id is null then raise exception 'That vehicle cannot be booked.'; end if;
  -- the guest came back to the same booking: the earlier pick is replaced
  update __P__.rentals set status = 'cancelled' where stay_id = p_stay and status = 'booked';
  begin
    insert into __P__.rentals (item_id, customer_id, starts_on, ends_on, price_thb, deposit_thb, notes, web, stay_id)
      values (it.id, s.customer_id, p_from, greatest(p_from, p_to), 0, it.deposit_thb,
        'Booked with the room. ' || to_char(coalesce(p_price, 0), 'FM999,999,990') || ' THB is paid with the room booking. Deposit at pick up.', true, p_stay)
      returning id into rid;
  exception when raise_exception then raise exception 'Sorry, that vehicle was just booked for some of those days. Choose another one.'; end;
  return rid;
end $q$;
$f$;
  revoke all on function __P__.rental_stay_book(uuid, uuid, date, date, int) from public, anon, authenticated;
  grant execute on function __P__.rental_stay_book(uuid, uuid, date, date, int) to service_role;

  -- a cancelled room booking frees its vehicle
  execute $f$
create or replace function __Q__.rental_stay_cancel() returns trigger language plpgsql security definer set search_path = '' as $q$
begin
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    update __P__.rentals set status = 'cancelled' where stay_id = new.id and status = 'booked';
  end if;
  return new;
end $q$;
$f$;
  drop trigger if exists rental_stay_cancel on __P__.stays;
  create trigger rental_stay_cancel after update of status on __P__.stays for each row execute function __Q__.rental_stay_cancel();
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'rentals_stay:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
