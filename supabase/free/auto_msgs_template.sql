insert into mf.template (ord, phase, kind, name, sql) values (310501, 3, 'patch', 'auto_msgs:310501', $TPL$create table if not exists __P__.auto_flows (
  id uuid primary key default gen_random_uuid(), name text not null, tag text not null,
  kind text not null default 'stay' check (kind in ('stay','private','package','agency')),
  channel text not null default 'wa_else_email' check (channel in ('wa','email','both','wa_else_email')),
  active boolean not null default false, created_at timestamptz not null default now());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (310502, 3, 'patch', 'auto_msgs:310502', $TPL$create table if not exists __P__.auto_steps (
  id uuid primary key default gen_random_uuid(), flow_id uuid not null references __P__.auto_flows(id) on delete cascade,
  ord int not null default 0, trigger text not null default 'booked' check (trigger in ('booked','before','after')),
  hours int not null default 0, subject text, body text not null default '', wa_template text, wa_params text[],
  active boolean not null default true, active_since timestamptz not null default now());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (310503, 3, 'patch', 'auto_msgs:310503', $TPL$create table if not exists __Q__.auto_sent (
  step_id uuid not null, customer_id uuid not null, ref uuid not null, sent_at timestamptz not null default now(),
  channel text, status text not null, error text, primary key (step_id, customer_id, ref));$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (310504, 3, 'patch', 'auto_msgs:310504', $TPL$alter table __P__.auto_flows enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (310505, 3, 'patch', 'auto_msgs:310505', $TPL$alter table __P__.auto_steps enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (310506, 3, 'patch', 'auto_msgs:310506', $TPL$alter table __Q__.auto_sent enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410601, 4, 'patch', 'auto_msgs:410601', $TPL$create or replace function __Q__.auto_tags_cfg() returns jsonb language sql stable security definer set search_path to '' as $f$
  select jsonb_build_object('stay', 'pangea', 'one_private', '1p', 'package', 'member', 'agency', 'agency')
    || coalesce((select case when value ~ '^\s*\{' then value::jsonb end from __P__.app_settings where key = 'auto_tags'), '{}'::jsonb)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410602, 4, 'patch', 'auto_msgs:410602', $TPL$create or replace function __Q__.auto_tag_run() returns int language plpgsql security definer set search_path to '' as $f$
declare c jsonb := __Q__.auto_tags_cfg(); n int := 0; k int; t text;
begin
  t := lower(nullif(btrim(c->>'stay'), ''));
  if t is not null then
    update __P__.customers cu set tags = array_append(coalesce(cu.tags, '{}'), t)
    where not (coalesce(cu.tags, '{}') @> array[t]) and not coalesce(cu.is_agency, false)
      and exists (select 1 from __P__.stays s where s.customer_id = cu.id and coalesce(s.status, '') <> 'cancelled' and s.created_at > now() - interval '2 days');
    get diagnostics k = row_count; n := n + k;
  end if;
  t := lower(nullif(btrim(c->>'one_private'), ''));
  if t is not null then
    update __P__.customers cu set tags = array_append(coalesce(cu.tags, '{}'), t)
    where not (coalesce(cu.tags, '{}') @> array[t]) and not coalesce(cu.is_agency, false)
      and exists (select 1 from __P__.privates p where p.customer_id = cu.id and p.purchase_id is null and coalesce(p.status, '') <> 'cancelled' and p.created_at > now() - interval '2 days')
      and (select count(*) from __P__.privates p where p.customer_id = cu.id and coalesce(p.status, '') <> 'cancelled') = 1;
    get diagnostics k = row_count; n := n + k;
  end if;
  t := lower(nullif(btrim(c->>'package'), ''));
  if t is not null then
    update __P__.customers cu set tags = array_append(coalesce(cu.tags, '{}'), t)
    where not (coalesce(cu.tags, '{}') @> array[t]) and not coalesce(cu.is_agency, false)
      and exists (select 1 from __P__.purchases u where u.customer_id = cu.id and not coalesce(u.cancelled, false) and u.created_at > now() - interval '2 days');
    get diagnostics k = row_count; n := n + k;
  end if;
  t := lower(nullif(btrim(c->>'agency'), ''));
  if t is not null then
    update __P__.customers cu set tags = array_append(coalesce(cu.tags, '{}'), t)
    where not (coalesce(cu.tags, '{}') @> array[t]) and not coalesce(cu.is_agency, false)
      and exists (select 1 from __P__.agency_bookings a where a.customer_id = cu.id and a.created_at > now() - interval '2 days');
    get diagnostics k = row_count; n := n + k;
  end if;
  return n;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410603, 4, 'patch', 'auto_msgs:410603', $TPL$create or replace function __Q__.auto_bookings() returns table (kind text, ref uuid, customer_id uuid, created_at timestamptz, start_at timestamptz, end_at timestamptz, what text)
language sql stable security definer set search_path to '' as $f$
  select 'stay', s.id, s.customer_id, s.created_at, (s.check_in + time '14:00') at time zone 'Asia/Bangkok', (s.check_out + time '11:00') at time zone 'Asia/Bangkok',
    coalesce((select r.name from __P__.rooms r where r.id = s.room_id), 'room')
  from __P__.stays s where coalesce(s.status, '') <> 'cancelled' and s.check_out > __Q__.bkk_today() - 10
  union all
  select 'private', p.id, p.customer_id, p.created_at, (p.date + p.start_time) at time zone 'Asia/Bangkok', (p.date + p.start_time) at time zone 'Asia/Bangkok' + make_interval(mins => coalesce(p.minutes, 60)),
    'private' || coalesce(' with ' || (select st.name from __P__.staff st where st.id = p.coach_id), '')
  from __P__.privates p where p.status in ('confirmed','done') and p.date > __Q__.bkk_today() - 10
  union all
  select 'package', u.id, u.customer_id, u.created_at, (coalesce(u.starts_on, u.purchased_on, u.created_at::date) + time '08:00') at time zone 'Asia/Bangkok',
    (coalesce(u.expires_on, coalesce(u.starts_on, u.created_at::date) + coalesce(u.duration_days, 1)) + time '20:00') at time zone 'Asia/Bangkok', coalesce(u.package_name, 'package')
  from __P__.purchases u where not coalesce(u.cancelled, false) and coalesce(u.expires_on, __Q__.bkk_today()) > __Q__.bkk_today() - 10
  union all
  select 'agency', a.id, a.customer_id, a.created_at, (a.date + coalesce(a.time, time '09:00')) at time zone 'Asia/Bangkok', (coalesce(a.end_date, a.date) + coalesce(a.time, time '09:00')) at time zone 'Asia/Bangkok' + interval '2 hours',
    coalesce(nullif(a.product, ''), 'booking')
  from __P__.agency_bookings a where a.customer_id is not null and coalesce(a.status, '') not in ('cancelled','declined') and a.date > __Q__.bkk_today() - 10
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410604, 4, 'patch', 'auto_msgs:410604', $TPL$create or replace function __P__.auto_due() returns jsonb language plpgsql security definer set search_path to '' as $f$
declare out jsonb;
begin
  perform __Q__.auto_tag_run();
  select coalesce(jsonb_agg(jsonb_build_object('step_id', st.id, 'flow', f.name, 'channel', f.channel, 'customer_id', cu.id, 'ref', b.ref,
      'name', split_part(btrim(coalesce(cu.name, '')), ' ', 1), 'full_name', cu.name, 'email', cu.email,
      'phone', coalesce((select ch.social_id from __P__.chats ch where ch.kind = 'wa' and ch.customer_id = cu.id order by ch.last_at desc nulls last limit 1), __Q__.wa_number(cu.phone, (select __Q__.wa_remind_cfg()->>'cc'))),
      'subject', st.subject, 'body', st.body, 'wa_template', st.wa_template, 'wa_params', to_jsonb(st.wa_params),
      'date', to_char(b.start_at at time zone 'Asia/Bangkok', 'FMDay DD FMMonth'), 'time', to_char(b.start_at at time zone 'Asia/Bangkok', 'HH24:MI'), 'what', b.what)), '[]'::jsonb)
  into out
  from __P__.auto_flows f
  join __P__.auto_steps st on st.flow_id = f.id and st.active
  join __Q__.auto_bookings() b on b.kind = f.kind
  join __P__.customers cu on cu.id = b.customer_id and coalesce(cu.tags, '{}') @> array[lower(f.tag)] and not coalesce(cu.is_agency, false)
  where f.active and b.created_at > greatest(f.created_at, st.active_since)
    and (st.trigger <> 'after' or cu.marketing_ok is distinct from false)
    and case st.trigger
      when 'booked' then now() >= b.created_at + make_interval(mins => greatest(10, st.hours * 60)) and now() < b.start_at
      when 'before' then now() >= b.start_at - make_interval(hours => st.hours) and now() < b.start_at
      else now() >= b.end_at + make_interval(hours => st.hours) and now() < b.end_at + make_interval(hours => st.hours + 48) end
    and not exists (select 1 from __Q__.auto_sent x where x.step_id = st.id and x.customer_id = cu.id and x.ref = b.ref)
  limit 100;
  return out;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410605, 4, 'patch', 'auto_msgs:410605', $TPL$create or replace function __P__.auto_sent_mark(p_step uuid, p_customer uuid, p_ref uuid, p_channel text, p_status text, p_error text default null)
returns void language sql security definer set search_path to '' as $f$
  insert into __Q__.auto_sent (step_id, customer_id, ref, channel, status, error) values (p_step, p_customer, p_ref, p_channel, p_status, left(p_error, 300))
  on conflict do nothing
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410606, 4, 'patch', 'auto_msgs:410606', $TPL$create or replace function __P__.auto_get() returns jsonb language plpgsql stable security definer set search_path to '' as $f$
begin
  if not exists (select 1 from __P__.staff s where s.user_id = auth.uid() and s.active and s.role = 'manager') then raise exception 'Only a manager can see this.'; end if;
  return jsonb_build_object('tags', __Q__.auto_tags_cfg(),
    'flows', coalesce((select jsonb_agg(to_jsonb(f) || jsonb_build_object('steps', coalesce((select jsonb_agg(to_jsonb(s) order by s.ord, s.hours) from __P__.auto_steps s where s.flow_id = f.id), '[]'::jsonb),
      'sent', (select count(*) from __Q__.auto_sent x join __P__.auto_steps s on s.id = x.step_id where s.flow_id = f.id and x.status = 'sent')) order by f.created_at) from __P__.auto_flows f), '[]'::jsonb),
    'last', coalesce((select jsonb_agg(r order by r.sent_at desc) from (select x.sent_at, x.channel, x.status, x.error, cu.name, s.trigger, f.name as flow
      from __Q__.auto_sent x join __P__.auto_steps s on s.id = x.step_id join __P__.auto_flows f on f.id = s.flow_id left join __P__.customers cu on cu.id = x.customer_id
      order by x.sent_at desc limit 15) r), '[]'::jsonb));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410607, 4, 'patch', 'auto_msgs:410607', $TPL$create or replace function __P__.auto_save(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $f$
declare fid uuid := nullif(p->>'id','')::uuid; s jsonb; keep uuid[] := '{}'; sid uuid; i int := 0;
begin
  if not exists (select 1 from __P__.staff x where x.user_id = auth.uid() and x.active and x.role = 'manager') then raise exception 'Only a manager can change this.'; end if;
  if coalesce((p->>'delete')::boolean, false) then delete from __P__.auto_flows where id = fid; return fid; end if;
  if coalesce(btrim(p->>'name'), '') = '' or coalesce(btrim(p->>'tag'), '') = '' then raise exception 'Give it a name and a tag.'; end if;
  if fid is null then
    insert into __P__.auto_flows (name, tag, kind, channel, active) values (btrim(p->>'name'), lower(btrim(p->>'tag')), coalesce(p->>'kind','stay'), coalesce(p->>'channel','wa_else_email'), coalesce((p->>'active')::boolean, false)) returning id into fid;
  else
    update __P__.auto_flows set name = btrim(p->>'name'), tag = lower(btrim(p->>'tag')), kind = coalesce(p->>'kind', kind), channel = coalesce(p->>'channel', channel),
      active = coalesce((p->>'active')::boolean, active) where id = fid;
  end if;
  for s in select * from jsonb_array_elements(coalesce(p->'steps', '[]'::jsonb)) loop
    i := i + 1; sid := nullif(s->>'id','')::uuid;
    if sid is not null and exists (select 1 from __P__.auto_steps where id = sid and flow_id = fid) then
      update __P__.auto_steps set ord = i, trigger = coalesce(s->>'trigger', trigger), hours = greatest(0, least(2000, coalesce((s->>'hours')::int, 0))),
        subject = nullif(btrim(s->>'subject'), ''), body = coalesce(s->>'body', ''),
        wa_template = case when body is distinct from coalesce(s->>'body', '') then null else wa_template end,
        wa_params = case when body is distinct from coalesce(s->>'body', '') then null else wa_params end,
        active_since = case when not active and coalesce((s->>'active')::boolean, true) then now() else active_since end,
        active = coalesce((s->>'active')::boolean, true) where id = sid;
    else
      insert into __P__.auto_steps (flow_id, ord, trigger, hours, subject, body, active) values (fid, i, coalesce(s->>'trigger','booked'), greatest(0, least(2000, coalesce((s->>'hours')::int, 0))),
        nullif(btrim(s->>'subject'), ''), coalesce(s->>'body', ''), coalesce((s->>'active')::boolean, true)) returning id into sid;
    end if;
    keep := keep || sid;
  end loop;
  delete from __P__.auto_steps where flow_id = fid and not (id = any(keep));
  return fid;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410608, 4, 'patch', 'auto_msgs:410608', $TPL$create or replace function __P__.auto_tags_set(p jsonb) returns void language plpgsql security definer set search_path to '' as $f$
begin
  if not exists (select 1 from __P__.staff x where x.user_id = auth.uid() and x.active and x.role = 'manager') then raise exception 'Only a manager can change this.'; end if;
  insert into __P__.app_settings (key, value) values ('auto_tags', jsonb_build_object(
    'stay', lower(left(btrim(coalesce(p->>'stay','')), 30)), 'one_private', lower(left(btrim(coalesce(p->>'one_private','')), 30)),
    'package', lower(left(btrim(coalesce(p->>'package','')), 30)), 'agency', lower(left(btrim(coalesce(p->>'agency','')), 30)))::text)
  on conflict (key) do update set value = excluded.value;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410609, 4, 'patch', 'auto_msgs:410609', $TPL$create or replace function __P__.auto_step_template(p_step uuid, p_name text, p_params text[]) returns void language sql security definer set search_path to '' as $f$
  update __P__.auto_steps set wa_template = p_name, wa_params = p_params where id = p_step
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202901, 11, 'patch', 'auto_msgs:1202901', $TPL$revoke all on function __P__.auto_due() from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202902, 11, 'patch', 'auto_msgs:1202902', $TPL$revoke all on function __P__.auto_sent_mark(uuid, uuid, uuid, text, text, text) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202903, 11, 'patch', 'auto_msgs:1202903', $TPL$revoke all on function __P__.auto_step_template(uuid, text, text[]) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202904, 11, 'patch', 'auto_msgs:1202904', $TPL$grant execute on function __P__.auto_due() to service_role;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202905, 11, 'patch', 'auto_msgs:1202905', $TPL$grant execute on function __P__.auto_sent_mark(uuid, uuid, uuid, text, text, text) to service_role;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202906, 11, 'patch', 'auto_msgs:1202906', $TPL$grant execute on function __P__.auto_step_template(uuid, text, text[]) to service_role;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202907, 11, 'patch', 'auto_msgs:1202907', $TPL$revoke all on function __P__.auto_get() from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202908, 11, 'patch', 'auto_msgs:1202908', $TPL$revoke all on function __P__.auto_save(jsonb) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202909, 11, 'patch', 'auto_msgs:1202909', $TPL$revoke all on function __P__.auto_tags_set(jsonb) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202910, 11, 'patch', 'auto_msgs:1202910', $TPL$grant execute on function __P__.auto_get() to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202911, 11, 'patch', 'auto_msgs:1202911', $TPL$grant execute on function __P__.auto_save(jsonb) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202912, 11, 'patch', 'auto_msgs:1202912', $TPL$grant execute on function __P__.auto_tags_set(jsonb) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'auto_msgs:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
