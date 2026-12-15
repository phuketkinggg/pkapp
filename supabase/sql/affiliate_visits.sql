-- Affiliates can see visits through their link (feature affiliates): the website records a visit that came with ?ref=<code>
-- as the source "Referral: <code>" (pk/site.js, site_track). The affiliate's own card and the Affiliates list show
-- the visits in the last 30 days and in all, so a partner can test their link without anyone booking.
create index if not exists site_events_src_at on public.site_events (src, at) where src like 'Referral: %';

create or replace function private.aff_visits(p_code text) returns jsonb
language sql stable security definer set search_path = '' as $f$
  select jsonb_build_object(
    'visits_30', (select count(distinct e.sid) from public.site_events e where e.src = 'Referral: ' || lower(p_code) and e.at > now() - interval '30 days'),
    'visits_all', (select count(distinct e.sid) from public.site_events e where e.src = 'Referral: ' || lower(p_code)),
    'last_visit', (select max(e.at) from public.site_events e where e.src = 'Referral: ' || lower(p_code)));
$f$;
revoke all on function private.aff_visits(text) from public, anon, authenticated;

create or replace function public.affiliate_mine() returns jsonb
language plpgsql stable security definer set search_path = '' as $f$
declare a public.affiliates;
begin
  select af.* into a from public.affiliates af join public.customers c on c.id = af.customer_id
  where c.user_id = auth.uid() and af.active order by af.created_at limit 1;
  if not found then return null; end if;
  return private.aff_row(a, false) || private.aff_visits(a.code);
end $f$;

create or replace function public.affiliates_list() returns jsonb
language plpgsql stable security definer set search_path = '' as $f$
begin
  if not private.is_desk() then raise exception 'Not allowed.'; end if;
  return coalesce((select jsonb_agg(private.aff_row(a, true) || private.aff_visits(a.code) order by a.active desc, a.name) from public.affiliates a), '[]'::jsonb);
end $f$;
