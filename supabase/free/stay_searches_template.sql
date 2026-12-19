insert into mf.template (ord, phase, kind, name, sql) values (1008702, 10, 'patch', 'stay_searches:1008702', $TPL$do $p$
declare f text; g text; r regprocedure;
begin
  select p.oid::regprocedure into r from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = '__P__' and p.proname = 'site_track' limit 1;
  if r is null then raise notice 'no site_track, skipped'; return; end if;
  f := pg_get_functiondef(r);
  if position('stay_search' in f) > 0 then return; end if;
  g := replace(f, '''stay_full'',''stay_room''', '''stay_full'',''stay_search'',''stay_room''');
  if g = f then raise notice 'site_track is an older version, stay_search skipped'; return; end if;
  execute g;
  if position('stay_search' in pg_get_functiondef(r)) = 0 then raise exception 'site_track stay_search patch did not apply'; end if;
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409802, 4, 'patch', 'stay_searches:409802', $TPL$create or replace function __P__.stay_searches(p_days int) returns jsonb
language plpgsql stable security definer set search_path = '' as $f$
declare since timestamptz := now() - make_interval(days => least(greatest(coalesce(p_days, 30), 1), 365));
begin
  if not coalesce(__Q__.staff_role() in ('manager','admin','front_desk','resort'), false) then raise exception 'Only the office can see this.'; end if;
  return (with s as (
      select e.sid, e.at, e.src, e.dev, e.tz, e.lang, split_part(e.item, '|', 1) f, split_part(e.item, '|', 2) t,
             nullif(split_part(e.item, '|', 3), '')::int free, nullif(split_part(e.item, '|', 4), '')::int total
      from __P__.site_events e where e.ev = 'stay_search' and e.at >= since and e.item ~ '^\d{4}-\d{2}-\d{2}\|\d{4}-\d{2}-\d{2}\|\d+\|\d+$'),
    g as (select f, t, sid, max(at) at, min(free) free, max(total) total, max(src) src, max(dev) dev, max(tz) tz, max(lang) lang from s group by f, t, sid)
    select jsonb_build_object(
      'since', since,
      'searches', (select count(*) from g),
      'visitors', (select count(distinct sid) from g),
      'full', (select count(*) from g where free = 0),
      'booked', (select count(*) from g where exists (select 1 from __P__.stays st where st.check_in = g.f::date and st.check_out = g.t::date and st.created_at >= g.at - interval '1 hour' and st.status <> 'cancelled')),
      'rows', coalesce((select jsonb_agg(jsonb_build_object('from', g.f, 'to', g.t, 'nights', g.t::date - g.f::date, 'at', g.at, 'free', g.free, 'rooms', g.total,
          'src', g.src, 'dev', g.dev, 'tz', g.tz, 'lang', g.lang,
          'booked', exists (select 1 from __P__.stays st where st.check_in = g.f::date and st.check_out = g.t::date and st.created_at >= g.at - interval '1 hour' and st.status <> 'cancelled'))
        order by g.at desc) from (select * from g order by at desc limit 500) g), '[]'::jsonb)));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201802, 11, 'patch', 'stay_searches:1201802', $TPL$revoke all on function __P__.stay_searches(int) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201803, 11, 'patch', 'stay_searches:1201803', $TPL$grant execute on function __P__.stay_searches(int) to authenticated;$TPL$);
