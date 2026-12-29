-- Floating lunch break (feature lunch_float, off unless a business turns it on).
-- A team member with "Floating lunch" ticked takes one 1 hour lunch break a day, whenever they choose:
-- Start lunch break clocks them out, Back from lunch clocks them in again. Back after more than 1 hour: the manager gets a notice.
alter table public.staff add column if not exists lunch_float boolean not null default false;
-- staff columns are granted one by one to logged in users: without this the whole staff list fails to load
do $$ begin if exists (select 1 from information_schema.column_privileges where table_schema='public' and table_name='staff' and grantee='authenticated' and privilege_type='SELECT' and column_name='break_end') then grant select (lunch_float) on public.staff to authenticated; end if; end $$;

create table if not exists public.staff_lunch (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references public.staff(id) on delete cascade,
  day date not null,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  over_min int);
create index if not exists staff_lunch_staff_day on public.staff_lunch (staff_id, day);
alter table public.staff_lunch enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'staff_lunch' and policyname = 'staff_lunch_mgr') then
    create policy staff_lunch_mgr on public.staff_lunch for select to authenticated using (coalesce(private.staff_role(), '') in ('manager', 'admin'));
  end if;
end $$;

-- notices can be a late lunch
do $$
declare d text; n text;
begin
  select pg_get_constraintdef(oid), conname into d, n from pg_constraint
    where conrelid = 'public.notices'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%kind%' limit 1;
  if d is not null and position('''lunch''' in d) = 0 and position('ARRAY[' in d) > 0 then
    execute 'alter table public.notices drop constraint ' || quote_ident(n);
    execute 'alter table public.notices add constraint ' || quote_ident(n) || ' ' || replace(d, 'ARRAY[', 'ARRAY[''lunch''::text, ');
  end if;
end $$;

-- my lunch today: is it on for me, have I had it, am I on it now
create or replace function public.staff_lunch_today() returns jsonb
language plpgsql stable security definer set search_path to '' as $f$
declare me uuid := private.my_staff_id(); t date := private.bkk_today(); l public.staff_lunch;
begin
  if me is null or not private.feature('lunch_float', false) or not exists (select 1 from public.staff where id = me and lunch_float) then return jsonb_build_object('on', false); end if;
  select * into l from public.staff_lunch where staff_id = me and day = t order by started_at desc limit 1;
  return jsonb_build_object('on', true, 'started_at', l.started_at, 'ended_at', l.ended_at, 'back_by', l.started_at + interval '1 hour', 'over_min', l.over_min);
end $f$;

-- Start lunch break / Back from lunch (with the staff QR code, like clocking in)
create or replace function public.staff_lunch(p_code text, p_action text, p_device text default null) returns jsonb
language plpgsql security definer set search_path to '' as $f$
declare me uuid := private.my_staff_id(); t date := private.bkk_today(); pt text; c public.staff_clock; l public.staff_lunch; v_over int; v_name text;
begin
  if me is null then raise exception 'This login is not a staff member.'; end if;
  if not private.feature('lunch_float', false) or not exists (select 1 from public.staff where id = me and lunch_float) then raise exception 'You do not have a floating lunch break. Ask your manager.'; end if;
  pt := private.clock_point_for(p_code, me);
  select * into l from public.staff_lunch where staff_id = me and day = t order by started_at desc limit 1 for update;
  if p_action = 'start' then
    if l.id is not null then raise exception 'You have had your lunch break today.'; end if;
    select * into c from public.staff_clock where staff_id = me and kind = 'shift' and not voided and out_at is null and day >= t - 1 order by in_at desc limit 1 for update;
    if c.id is null then raise exception 'Clock in first, then start your lunch break.'; end if;
    update public.staff_clock set out_at = now(), out_device = left(p_device, 64) where id = c.id;
    insert into public.staff_lunch (staff_id, day) values (me, t) returning * into l;
    return jsonb_build_object('action', 'lunch', 'back_by', l.started_at + interval '1 hour');
  elsif p_action = 'end' then
    if l.id is null or l.ended_at is not null then raise exception 'You are not on your lunch break.'; end if;
    v_over := greatest(0, floor(extract(epoch from (now() - l.started_at)) / 60)::int - 60);
    update public.staff_lunch set ended_at = now(), over_min = v_over where id = l.id;
    insert into public.staff_clock (staff_id, kind, ref_id, day, in_at, in_device, point) values (me, 'shift', null, t, now(), left(p_device, 64), pt);
    if v_over > 0 then
      select name into v_name from public.staff where id = me;
      insert into public.notices (kind, title, detail) values ('lunch', 'Late back from lunch: ' || coalesce(v_name, 'a team member'),
        coalesce(v_name, 'They') || ' took ' || (60 + v_over) || ' minutes for lunch, ' || v_over || ' more than the 1 hour.');
    end if;
    return jsonb_build_object('action', 'back', 'over_min', v_over);
  end if;
  raise exception 'Start or end your lunch break.';
end $f$;

notify pgrst, 'reload schema';
