insert into mf.template (ord, phase, kind, name, sql) values (311998, 3, 'patch', 'room_bill_lock:311998', $TPL$alter table __P__.staff add column if not exists settle_rooms boolean not null default false;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010998, 10, 'patch', 'room_bill_lock:1010998', $TPL$do $g$ begin
  if exists (select 1 from information_schema.column_privileges where table_schema = '__P__' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'SELECT') then
    grant select (settle_rooms) on __P__.staff to authenticated;
  end if;
  if exists (select 1 from information_schema.column_privileges where table_schema = '__P__' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'UPDATE') then
    grant update (settle_rooms) on __P__.staff to authenticated;
  end if;
end $g$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411998, 4, 'patch', 'room_bill_lock:411998', $TPL$create or replace function __Q__.can_settle_rooms() returns boolean language sql stable security definer set search_path to '' as $f$
  select case when not __Q__.feature('room_bill_lock', false) then true
              when (select auth.uid()) is null then true
              else coalesce((select s.role in ('manager','admin') or coalesce(s.settle_rooms, false)
                             from __P__.staff s where s.user_id = (select auth.uid()) and s.active limit 1), false) end
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1204248, 11, 'patch', 'room_bill_lock:1204248', $TPL$grant execute on function __Q__.can_settle_rooms() to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411999, 4, 'patch', 'room_bill_lock:411999', $TPL$create or replace function __Q__.stays_settle_guard() returns trigger language plpgsql security definer set search_path to '' as $f$
begin
  if new.settled is true and old.settled is distinct from true and not __Q__.can_settle_rooms() then
    raise exception 'A room bill is settled at the gym reception or by a manager. Please ask them.';
  end if;
  return new;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (906738, 9, 'patch', 'room_bill_lock:906738', $TPL$drop trigger if exists stays_settle_guard on __P__.stays;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (906739, 9, 'patch', 'room_bill_lock:906739', $TPL$create trigger stays_settle_guard before update of settled on __P__.stays for each row execute function __Q__.stays_settle_guard();$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010999, 10, 'patch', 'room_bill_lock:1010999', $TPL$do $m$
declare d text; n text;
begin
  if to_regprocedure('__P__.stay_close_period(uuid,date,text)') is null then raise notice 'stay_close_period missing, skipped'; return; end if;
  d := pg_get_functiondef('__P__.stay_close_period(uuid,date,text)'::regprocedure);
  if position('can_settle_rooms' in d) > 0 then return; end if;
  n := replace(d, $q$  if not __Q__.any_staff() then raise exception 'Not allowed.'; end if;
  select * into s from __P__.stays where id = p_stay for update;$q$,
    $q$  if not __Q__.any_staff() then raise exception 'Not allowed.'; end if;
  if not __Q__.can_settle_rooms() then raise exception 'A room bill is settled at the gym reception or by a manager. Please ask them.'; end if;
  select * into s from __P__.stays where id = p_stay for update;$q$);
  if n = d then raise notice 'stay_close_period: older version, skipped'; else execute n; end if;
end $m$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'room_bill_lock:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
