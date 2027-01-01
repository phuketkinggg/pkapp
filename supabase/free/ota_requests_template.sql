delete from mf.template where name like 'ota_requests:%';
insert into mf.template (ord, phase, kind, name, sql) values (312004, 3, 'patch', 'ota_requests:312004', $TPL$create table if not exists __P__.stay_requests (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references __P__.rooms(id) on delete cascade,
  feed text not null,
  external_id text not null unique,
  source_id uuid references __P__.booking_sources(id) on delete set null,
  site text,
  check_in date not null,
  check_out date not null,
  summary text,
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  status text not null default 'waiting' check (status in ('waiting', 'accepted', 'gone', 'declined')),
  stay_id uuid references __P__.stays(id) on delete set null,
  decided_by uuid,
  decided_at timestamptz
);
alter table __P__.stay_requests enable row level security;
revoke all on __P__.stay_requests from anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (412007, 4, 'patch', 'ota_requests:412007', $TPL$-- make the stay for a request (its placeholder guest, the same way the calendar sync does)
create or replace function __Q__.stay_request_make(p_id uuid, p_by uuid default null) returns uuid language plpgsql security definer set search_path to '' as $f$
declare r __P__.stay_requests; cid uuid; sid uuid;
begin
  select * into r from __P__.stay_requests where id = p_id for update;
  if r.id is null then return null; end if;
  if r.stay_id is not null then return r.stay_id; end if;
  select id into sid from __P__.stays where external_id = r.external_id;
  if sid is null then
    insert into __P__.customers (name, tags, lead_source, notes)
    values (coalesce(r.site, 'Booking site') || ' guest, ' || to_char(r.check_in, 'FMDD Mon'), array['ota'], r.site,
      'From the ' || coalesce(r.site, 'booking site') || ' calendar. Rename or merge when the guest arrives.') returning id into cid;
    insert into __P__.stays (customer_id, room_id, check_in, check_out, status, source_id, external_id, ical_feed, ical_seen_at, settled, training_included, notes)
    values (cid, r.room_id, r.check_in, r.check_out, 'booked', r.source_id, r.external_id, r.feed, now(), false, false,
      left(coalesce(r.site, 'Booking site') || ' booking from its calendar. ' || coalesce(r.summary, ''), 300)) returning id into sid;
  end if;
  update __P__.stay_requests set status = 'accepted', stay_id = sid, decided_by = p_by, decided_at = now() where id = r.id;
  return sid;
end $f$;

-- a waiting request with these dates (for a confirmation email): made into its stay
create or replace function __Q__.stay_request_take(p_in date, p_out date) returns uuid language plpgsql security definer set search_path to '' as $f$
declare v uuid;
begin
  if p_in is null or not __Q__.feature('ota_requests', false) then return null; end if;
  select id into v from __P__.stay_requests where status = 'waiting' and check_in = p_in and (p_out is null or check_out = p_out) order by first_seen desc limit 1;
  if v is null then return null; end if;
  return __Q__.stay_request_make(v, null);
end $f$;

-- the calendar sync (service role only): a request still there after 24 hours was accepted
create or replace function __P__.stay_request_auto(p_id uuid) returns uuid language sql security definer set search_path to '' as $f$
  select __Q__.stay_request_make(p_id, null)
$f$;
revoke execute on function __P__.stay_request_auto(uuid) from public, anon, authenticated;

-- the front desk: requests waiting
create or replace function __P__.stay_requests_list() returns jsonb language sql stable security definer set search_path to '' as $f$
  select case when not __Q__.is_desk() then '[]'::jsonb else coalesce((
    select jsonb_agg(jsonb_build_object('id', q.id, 'room', r.name, 'site', q.site, 'check_in', q.check_in, 'check_out', q.check_out,
      'first_seen', q.first_seen, 'auto_at', q.first_seen + interval '24 hours', 'summary', q.summary) order by q.check_in)
    from __P__.stay_requests q join __P__.rooms r on r.id = q.room_id
    where q.status = 'waiting' and q.check_out > __Q__.bkk_today()), '[]'::jsonb) end
$f$;
grant execute on function __P__.stay_requests_list() to authenticated;

-- the front desk: Accepted (makes the stay now) or Not accepting (the request is dropped from the app)
create or replace function __P__.stay_request_decide(p_id uuid, p_accept boolean) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare sid uuid;
begin
  if not __Q__.is_desk() then raise exception 'Only the front desk or a manager can do this.'; end if;
  if not exists (select 1 from __P__.stay_requests where id = p_id and status = 'waiting') then raise exception 'That request is no longer waiting.'; end if;
  if p_accept then
    sid := __Q__.stay_request_make(p_id, __Q__.my_staff_id());
    return jsonb_build_object('ok', true, 'stay', sid);
  end if;
  update __P__.stay_requests set status = 'declined', decided_by = __Q__.my_staff_id(), decided_at = now() where id = p_id;
  return jsonb_build_object('ok', true);
end $f$;
grant execute on function __P__.stay_request_decide(uuid, boolean) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1011009, 10, 'patch', 'ota_requests:1011009', $TPL$-- booking emails: a confirmation for a waiting request makes its stay, and the price the guest paid is kept on the stay
do $m$
declare r regprocedure; f text; g text;
begin
  r := to_regprocedure('__P__.agency_mail_ingest(jsonb,uuid)');
  if r is null then raise notice 'agency_mail_ingest missing, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('stay_request_take' in f) > 0 then return; end if;
  g := replace(f, $s$    if s.id is not null and nm is not null then
      if exists (select 1 from __P__.customers c where c.id = s.customer_id and c.name ilike '%guest%')$s$,
    $s$    if s.id is null then v := __Q__.stay_request_take(d, d2); if v is not null then select st.* into s from __P__.stays st where st.id = v; end if; end if;
    if s.id is not null and coalesce(nullif(p->>'price_thb', ''), '0') ~ '^[0-9]+(\.[0-9]+)?$' and (p->>'price_thb')::numeric > 0 then
      update __P__.stays set room_price_thb = coalesce(room_price_thb, round((p->>'price_thb')::numeric)::int),
        notes = left(concat_ws('. ', notes, 'Price on ' || coalesce(src, 'the booking site') || ': ' || round((p->>'price_thb')::numeric) || ' THB'
          || case when coalesce(nullif(p->>'payout_thb', ''), 'x') ~ '^[0-9]+(\.[0-9]+)?$' then ', payout to you ' || round((p->>'payout_thb')::numeric) || ' THB' else '' end), 1000)
        where id = s.id;
    end if;
    if s.id is not null and nm is not null then
      if exists (select 1 from __P__.customers c where c.id = s.customer_id and c.name ilike '%guest%')$s$);
  if g = f then raise notice 'agency_mail_ingest: older version, skipped'; return; end if;
  execute g;
  if position('stay_request_take' in pg_get_functiondef(r)) = 0 then raise exception 'agency_mail_ingest patch did not apply'; end if;
end $m$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'ota_requests:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
select count(*) gyms, count(*) filter (where to_regclass(g.schema_pub||'.stay_requests') is not null) table_ok,
 count(*) filter (where to_regprocedure(g.schema_pub||'.stay_requests_list()') is not null) list_ok,
 count(*) filter (where position('stay_request_take' in coalesce(pg_get_functiondef(to_regprocedure(g.schema_pub||'.agency_mail_ingest(jsonb,uuid)')),''))>0) mail_ok from mf.gyms g where status='ready'
