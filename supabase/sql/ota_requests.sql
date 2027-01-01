-- Airbnb booking requests wait for the business (feature ota_requests, off unless a business turns it on).
-- Airbnb's calendar shows a request to book the same as a confirmed booking, so a new Airbnb calendar booking is kept here as a request
-- and is not a stay yet. It becomes a stay when: the team taps Accepted, Airbnb's confirmation email comes in (booking emails),
-- or it is still on Airbnb's calendar after 24 hours (Airbnb drops a request that is declined or not answered in 24 hours).
-- While waiting, the room's dates are still closed on the other sites' calendars.
-- Booking emails also keep the price the guest paid (price_thb) and the payout (payout_thb) on the stay.
create table if not exists public.stay_requests (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  feed text not null,
  external_id text not null unique,
  source_id uuid references public.booking_sources(id) on delete set null,
  site text,
  check_in date not null,
  check_out date not null,
  summary text,
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  status text not null default 'waiting' check (status in ('waiting', 'accepted', 'gone', 'declined')),
  stay_id uuid references public.stays(id) on delete set null,
  decided_by uuid,
  decided_at timestamptz
);
alter table public.stay_requests enable row level security;
revoke all on public.stay_requests from anon, authenticated;

-- make the stay for a request (its placeholder guest, the same way the calendar sync does)
create or replace function private.stay_request_make(p_id uuid, p_by uuid default null) returns uuid language plpgsql security definer set search_path to '' as $f$
declare r public.stay_requests; cid uuid; sid uuid;
begin
  select * into r from public.stay_requests where id = p_id for update;
  if r.id is null then return null; end if;
  if r.stay_id is not null then return r.stay_id; end if;
  select id into sid from public.stays where external_id = r.external_id;
  if sid is null then
    insert into public.customers (name, tags, lead_source, notes)
    values (coalesce(r.site, 'Booking site') || ' guest, ' || to_char(r.check_in, 'FMDD Mon'), array['ota'], r.site,
      'From the ' || coalesce(r.site, 'booking site') || ' calendar. Rename or merge when the guest arrives.') returning id into cid;
    insert into public.stays (customer_id, room_id, check_in, check_out, status, source_id, external_id, ical_feed, ical_seen_at, settled, training_included, notes)
    values (cid, r.room_id, r.check_in, r.check_out, 'booked', r.source_id, r.external_id, r.feed, now(), false, false,
      left(coalesce(r.site, 'Booking site') || ' booking from its calendar. ' || coalesce(r.summary, ''), 300)) returning id into sid;
  end if;
  update public.stay_requests set status = 'accepted', stay_id = sid, decided_by = p_by, decided_at = now() where id = r.id;
  return sid;
end $f$;

-- a waiting request with these dates (for a confirmation email): made into its stay
create or replace function private.stay_request_take(p_in date, p_out date) returns uuid language plpgsql security definer set search_path to '' as $f$
declare v uuid;
begin
  if p_in is null or not private.feature('ota_requests', false) then return null; end if;
  select id into v from public.stay_requests where status = 'waiting' and check_in = p_in and (p_out is null or check_out = p_out) order by first_seen desc limit 1;
  if v is null then return null; end if;
  return private.stay_request_make(v, null);
end $f$;

-- the calendar sync (service role only): a request still there after 24 hours was accepted
create or replace function public.stay_request_auto(p_id uuid) returns uuid language sql security definer set search_path to '' as $f$
  select private.stay_request_make(p_id, null)
$f$;
revoke execute on function public.stay_request_auto(uuid) from public, anon, authenticated;

-- the front desk: requests waiting
create or replace function public.stay_requests_list() returns jsonb language sql stable security definer set search_path to '' as $f$
  select case when not private.is_desk() then '[]'::jsonb else coalesce((
    select jsonb_agg(jsonb_build_object('id', q.id, 'room', r.name, 'site', q.site, 'check_in', q.check_in, 'check_out', q.check_out,
      'first_seen', q.first_seen, 'auto_at', q.first_seen + interval '24 hours', 'summary', q.summary) order by q.check_in)
    from public.stay_requests q join public.rooms r on r.id = q.room_id
    where q.status = 'waiting' and q.check_out > private.bkk_today()), '[]'::jsonb) end
$f$;
grant execute on function public.stay_requests_list() to authenticated;

-- the front desk: Accepted (makes the stay now) or Not accepting (the request is dropped from the app)
create or replace function public.stay_request_decide(p_id uuid, p_accept boolean) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare sid uuid;
begin
  if not private.is_desk() then raise exception 'Only the front desk or a manager can do this.'; end if;
  if not exists (select 1 from public.stay_requests where id = p_id and status = 'waiting') then raise exception 'That request is no longer waiting.'; end if;
  if p_accept then
    sid := private.stay_request_make(p_id, private.my_staff_id());
    return jsonb_build_object('ok', true, 'stay', sid);
  end if;
  update public.stay_requests set status = 'declined', decided_by = private.my_staff_id(), decided_at = now() where id = p_id;
  return jsonb_build_object('ok', true);
end $f$;
grant execute on function public.stay_request_decide(uuid, boolean) to authenticated;

-- booking emails: a confirmation for a waiting request makes its stay, and the price the guest paid is kept on the stay
do $m$
declare r regprocedure; f text; g text;
begin
  r := to_regprocedure('public.agency_mail_ingest(jsonb,uuid)');
  if r is null then raise notice 'agency_mail_ingest missing, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('stay_request_take' in f) > 0 then return; end if;
  g := replace(f, $s$    if s.id is not null and nm is not null then
      if exists (select 1 from public.customers c where c.id = s.customer_id and c.name ilike '%guest%')$s$,
    $s$    if s.id is null then v := private.stay_request_take(d, d2); if v is not null then select st.* into s from public.stays st where st.id = v; end if; end if;
    if s.id is not null and coalesce(nullif(p->>'price_thb', ''), '0') ~ '^[0-9]+(\.[0-9]+)?$' and (p->>'price_thb')::numeric > 0 then
      update public.stays set room_price_thb = coalesce(room_price_thb, round((p->>'price_thb')::numeric)::int),
        notes = left(concat_ws('. ', notes, 'Price on ' || coalesce(src, 'the booking site') || ': ' || round((p->>'price_thb')::numeric) || ' THB'
          || case when coalesce(nullif(p->>'payout_thb', ''), 'x') ~ '^[0-9]+(\.[0-9]+)?$' then ', payout to you ' || round((p->>'payout_thb')::numeric) || ' THB' else '' end), 1000)
        where id = s.id;
    end if;
    if s.id is not null and nm is not null then
      if exists (select 1 from public.customers c where c.id = s.customer_id and c.name ilike '%guest%')$s$);
  if g = f then raise notice 'agency_mail_ingest: older version, skipped'; return; end if;
  execute g;
  if position('stay_request_take' in pg_get_functiondef(r)) = 0 then raise exception 'agency_mail_ingest patch did not apply'; end if;
end $m$;
notify pgrst, 'reload schema';
