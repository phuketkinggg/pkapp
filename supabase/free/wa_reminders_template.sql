insert into mf.template (ord, phase, kind, name, sql) values (310301, 3, 'patch', 'wa_reminders:310301', $TPL$create table if not exists __Q__.wa_reminders (
  kind text not null, ref_id uuid not null, sent_at timestamptz not null default now(), status text not null,
  error text, to_number text, mid text, primary key (kind, ref_id));$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (310302, 3, 'patch', 'wa_reminders:310302', $TPL$alter table __Q__.wa_reminders enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410401, 4, 'patch', 'wa_reminders:410401', $TPL$create or replace function __Q__.wa_remind_cfg() returns jsonb language sql stable security definer set search_path to '' as $f$
  select jsonb_build_object('minutes', 60, 'kinds', jsonb_build_array('private','class'), 'template', 'booking_reminder', 'lang', 'en', 'cc', '66', 'what', 'private lesson')
    || coalesce((select case when value ~ '^\s*\{' then value::jsonb end from __P__.app_settings where key = 'wa_remind'), '{}'::jsonb)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410402, 4, 'patch', 'wa_reminders:410402', $TPL$create or replace function __Q__.wa_number(p text, p_cc text) returns text language sql immutable set search_path to '' as $f$
  select case
    when d is null or length(d) < 8 then null
    when left(d, 2) = '00' then substr(d, 3)
    when left(d, 1) = '0' then coalesce(nullif(regexp_replace(coalesce(p_cc,''), '\D', '', 'g'), ''), '66') || substr(d, 2)
    else d end
  from (select nullif(regexp_replace(coalesce(p, ''), '\D', '', 'g'), '') as d) x
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410403, 4, 'patch', 'wa_reminders:410403', $TPL$create or replace function __P__.wa_remind_due() returns jsonb language sql stable security definer set search_path to '' as $f$
  with cfg as (select __Q__.wa_remind_cfg() c),
  win as (select now() as a, now() + make_interval(mins => greatest(5, least(1440, coalesce((c->>'minutes')::int, 60)))) as b, c from cfg),
  pv as (
    select 'private'::text as kind, p.id, (p.date + p.start_time) at time zone 'Asia/Bangkok' as at,
      case when coalesce(cu.is_agency, false) then coalesce(nullif(p.guest_name, ''), ab.guest_name, '')
        else coalesce(nullif(cu.name, ''), p.guest_name, ab.guest_name) end as name,
      coalesce(
        (select ch.social_id from __P__.chats ch where ch.kind = 'wa' and ch.customer_id = p.customer_id and p.customer_id is not null order by ch.last_at desc nulls last limit 1),
        __Q__.wa_number(case when coalesce(cu.is_agency, false) then null else cu.phone end, (select c->>'cc' from cfg)),
        __Q__.wa_number(ab.phone, (select c->>'cc' from cfg))) as num,
      coalesce(nullif((select c->>'what' from cfg), ''), 'private lesson') || coalesce(' with ' || (select st.name from __P__.staff st where st.id = p.coach_id), '') as what,
      p.customer_id
    from __P__.privates p
    left join __P__.customers cu on cu.id = p.customer_id
    left join lateral (select a.guest_name, a.phone from __P__.agency_bookings a where a.private_id = p.id limit 1) ab on true
    where p.status = 'confirmed' and not coalesce(p.walk_in, false)
      and p.date between __Q__.bkk_today() and __Q__.bkk_today() + 2),
  cl as (
    select 'class'::text as kind, a.id, (a.date + a.time) at time zone 'Asia/Bangkok' as at, a.guest_name as name,
      __Q__.wa_number(a.phone, (select c->>'cc' from cfg)) as num, coalesce(nullif(a.product, ''), 'class') as what, a.customer_id
    from __P__.agency_bookings a
    where a.kind = 'class' and a.time is not null and coalesce(a.status, '') not in ('cancelled', 'declined')
      and a.date between __Q__.bkk_today() and __Q__.bkk_today() + 2),
  allb as (select * from pv where (select c->'kinds' ? 'private' from cfg) union all select * from cl where (select c->'kinds' ? 'class' from cfg))
  select coalesce(jsonb_agg(jsonb_build_object('kind', x.kind, 'id', x.id, 'to', x.num, 'name', coalesce(split_part(btrim(x.name), ' ', 1), ''),
      'full_name', x.name, 'what', x.what, 'time', to_char(x.at at time zone 'Asia/Bangkok', 'HH24:MI'), 'customer_id', x.customer_id) order by x.at), '[]'::jsonb)
  from allb x, win
  where x.at > win.a and x.at <= win.b
    and not exists (select 1 from __Q__.wa_reminders r where r.kind = x.kind and r.ref_id = x.id)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410404, 4, 'patch', 'wa_reminders:410404', $TPL$create or replace function __P__.wa_remind_done(p_kind text, p_id uuid, p_status text, p_error text default null, p_to text default null, p_mid text default null)
returns void language sql security definer set search_path to '' as $f$
  insert into __Q__.wa_reminders (kind, ref_id, status, error, to_number, mid) values (p_kind, p_id, p_status, left(p_error, 300), p_to, p_mid)
  on conflict (kind, ref_id) do nothing
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410405, 4, 'patch', 'wa_reminders:410405', $TPL$create or replace function __P__.wa_remind_info() returns jsonb language plpgsql stable security definer set search_path to '' as $f$
begin
  if not exists (select 1 from __P__.staff s where s.user_id = auth.uid() and s.active and s.role in ('manager','front_desk')) then raise exception 'Only the front desk or a manager can see this.'; end if;
  return jsonb_build_object('cfg', __Q__.wa_remind_cfg(),
    'last', coalesce((select jsonb_agg(to_jsonb(r) order by r.sent_at desc) from (select kind, ref_id, sent_at, status, error, to_number from __Q__.wa_reminders order by sent_at desc limit 20) r), '[]'::jsonb));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410406, 4, 'patch', 'wa_reminders:410406', $TPL$create or replace function __P__.wa_remind_set(p jsonb) returns void language plpgsql security definer set search_path to '' as $f$
begin
  if not exists (select 1 from __P__.staff s where s.user_id = auth.uid() and s.active and s.role = 'manager') then raise exception 'Only a manager can change this.'; end if;
  insert into __P__.app_settings (key, value) values ('wa_remind', (jsonb_build_object(
    'minutes', greatest(5, least(1440, coalesce((p->>'minutes')::int, 60))),
    'kinds', coalesce(p->'kinds', '["private","class"]'::jsonb),
    'template', left(coalesce(nullif(btrim(p->>'template'), ''), 'booking_reminder'), 60),
    'lang', left(coalesce(nullif(btrim(p->>'lang'), ''), 'en'), 10),
    'cc', left(coalesce(nullif(regexp_replace(coalesce(p->>'cc',''), '\D', '', 'g'), ''), '66'), 4),
    'what', left(coalesce(nullif(btrim(p->>'what'), ''), 'private lesson'), 40)))::text)
  on conflict (key) do update set value = excluded.value;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202701, 11, 'patch', 'wa_reminders:1202701', $TPL$revoke all on function __P__.wa_remind_due() from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202702, 11, 'patch', 'wa_reminders:1202702', $TPL$revoke all on function __P__.wa_remind_done(text, uuid, text, text, text, text) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202703, 11, 'patch', 'wa_reminders:1202703', $TPL$grant execute on function __P__.wa_remind_due() to service_role;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202704, 11, 'patch', 'wa_reminders:1202704', $TPL$grant execute on function __P__.wa_remind_done(text, uuid, text, text, text, text) to service_role;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202705, 11, 'patch', 'wa_reminders:1202705', $TPL$revoke all on function __P__.wa_remind_info() from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202706, 11, 'patch', 'wa_reminders:1202706', $TPL$revoke all on function __P__.wa_remind_set(jsonb) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202707, 11, 'patch', 'wa_reminders:1202707', $TPL$grant execute on function __P__.wa_remind_info() to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202708, 11, 'patch', 'wa_reminders:1202708', $TPL$grant execute on function __P__.wa_remind_set(jsonb) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'wa_reminders:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
