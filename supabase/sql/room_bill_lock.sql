-- Room bills settled only by the gym reception or a manager (feature room_bill_lock).
-- Settling a room bill (or settling it up to a day) needs a manager, an admin, or a team member with "Can settle room bills"
-- (staff.settle_rooms). Everyone else can still add to the bill and send a card link; the guest paying online still settles it.
-- System work (no signed-in person, e.g. an online payment) is never blocked.

alter table public.staff add column if not exists settle_rooms boolean not null default false;
do $g$ begin
  if exists (select 1 from information_schema.column_privileges where table_schema = 'public' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'SELECT') then
    grant select (settle_rooms) on public.staff to authenticated;
  end if;
  if exists (select 1 from information_schema.column_privileges where table_schema = 'public' and table_name = 'staff' and grantee = 'authenticated' and privilege_type = 'UPDATE') then
    grant update (settle_rooms) on public.staff to authenticated;
  end if;
end $g$;

create or replace function private.can_settle_rooms() returns boolean language sql stable security definer set search_path to '' as $f$
  select case when not private.feature('room_bill_lock', false) then true
              when (select auth.uid()) is null then true
              else coalesce((select s.role in ('manager','admin') or coalesce(s.settle_rooms, false)
                             from public.staff s where s.user_id = (select auth.uid()) and s.active limit 1), false) end
$f$;
grant execute on function private.can_settle_rooms() to authenticated;

-- settling the whole bill (the app sets stays.settled)
create or replace function private.stays_settle_guard() returns trigger language plpgsql security definer set search_path to '' as $f$
begin
  if new.settled is true and old.settled is distinct from true and not private.can_settle_rooms() then
    raise exception 'A room bill is settled at the gym reception or by a manager. Please ask them.';
  end if;
  return new;
end $f$;
drop trigger if exists stays_settle_guard on public.stays;
create trigger stays_settle_guard before update of settled on public.stays for each row execute function private.stays_settle_guard();

-- settling up to a day
do $m$
declare d text; n text;
begin
  if to_regprocedure('public.stay_close_period(uuid,date,text)') is null then raise notice 'stay_close_period missing, skipped'; return; end if;
  d := pg_get_functiondef('public.stay_close_period(uuid,date,text)'::regprocedure);
  if position('can_settle_rooms' in d) > 0 then return; end if;
  n := replace(d, $q$  if not private.any_staff() then raise exception 'Not allowed.'; end if;
  select * into s from public.stays where id = p_stay for update;$q$,
    $q$  if not private.any_staff() then raise exception 'Not allowed.'; end if;
  if not private.can_settle_rooms() then raise exception 'A room bill is settled at the gym reception or by a manager. Please ask them.'; end if;
  select * into s from public.stays where id = p_stay for update;$q$);
  if n = d then raise notice 'stay_close_period: older version, skipped'; else execute n; end if;
end $m$;
notify pgrst, 'reload schema';
