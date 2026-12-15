insert into mf.template (ord, phase, kind, name, sql) values (1008301, 10, 'patch', 'affiliate_visits:1008301', $TPL$create index if not exists site_events_src_at on __P__.site_events (src, at) where src like 'Referral: %';$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409301, 4, 'patch', 'affiliate_visits:409301', $TPL$create or replace function __Q__.aff_visits(p_code text) returns jsonb
language sql stable security definer set search_path = '' as $f$
  select jsonb_build_object(
    'visits_30', (select count(distinct e.sid) from __P__.site_events e where e.src = 'Referral: ' || lower(p_code) and e.at > now() - interval '30 days'),
    'visits_all', (select count(distinct e.sid) from __P__.site_events e where e.src = 'Referral: ' || lower(p_code)),
    'last_visit', (select max(e.at) from __P__.site_events e where e.src = 'Referral: ' || lower(p_code)));
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201301, 11, 'patch', 'affiliate_visits:1201301', $TPL$revoke all on function __Q__.aff_visits(text) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409302, 4, 'patch', 'affiliate_visits:409302', $TPL$create or replace function __P__.affiliate_mine() returns jsonb
language plpgsql stable security definer set search_path = '' as $f$
declare a __P__.affiliates;
begin
  select af.* into a from __P__.affiliates af join __P__.customers c on c.id = af.customer_id
  where c.user_id = auth.uid() and af.active order by af.created_at limit 1;
  if not found then return null; end if;
  return __Q__.aff_row(a, false) || __Q__.aff_visits(a.code);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409303, 4, 'patch', 'affiliate_visits:409303', $TPL$create or replace function __P__.affiliates_list() returns jsonb
language plpgsql stable security definer set search_path = '' as $f$
begin
  if not __Q__.is_desk() then raise exception 'Not allowed.'; end if;
  return coalesce((select jsonb_agg(__Q__.aff_row(a, true) || __Q__.aff_visits(a.code) order by a.active desc, a.name) from __P__.affiliates a), '[]'::jsonb);
end $f$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'affiliate_visits:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
