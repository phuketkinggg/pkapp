delete from mf.template where name like 'today_replies:%';
insert into mf.template (ord, phase, kind, name, sql) values (1005501, 10, 'patch', 'today_replies:1005501', $TPL$do $p$
begin
  if to_regclass('__Q__.inbound_mails') is null or not exists (select 1 from pg_attribute where attrelid = to_regclass('__Q__.inbound_mails') and attname = 'draft_state' and not attisdropped) then
    raise notice 'no email drafts here (needs mail_drafts.sql), skipped'; return; end if;
  alter table __Q__.inbound_mails add column if not exists draft_seen_at timestamptz;

  execute $f$
create or replace function __P__.today_replies() returns jsonb language plpgsql stable security definer set search_path to '' as $q$
begin
  if not exists (select 1 from __P__.staff s where s.user_id = auth.uid() and s.active and s.role in ('manager','admin')) then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'from', m.sender, 'subject', m.subject, 'draft', m.draft, 'thread', m.thread_id,
      'state', m.draft_state, 'at', coalesce(m.sent_at, m.received_at), 'text', left(m.body, 600)) order by coalesce(m.sent_at, m.received_at) desc)
    from __Q__.inbound_mails m where m.kind = 'inbox' and m.draft_state in ('ready','made') and m.draft_seen_at is null
      and coalesce(m.sent_at, m.received_at) > now() - interval '7 days'), '[]'::jsonb);
end $q$;
$f$;

  execute $f$
create or replace function __P__.mail_draft_seen(p_id uuid) returns void language plpgsql security definer set search_path to '' as $q$
begin
  if not exists (select 1 from __P__.staff s where s.user_id = auth.uid() and s.active and s.role in ('manager','admin')) then raise exception 'Not allowed.'; end if;
  update __Q__.inbound_mails set draft_seen_at = now() where id = p_id;
end $q$;
$f$;

  -- the alert: "Email received, a reply is drafted", and a tap opens Today
  if to_regprocedure('__Q__.mail_draft_push(uuid)') is not null then
    execute $f$
create or replace function __Q__.mail_draft_push(p_id uuid) returns jsonb language plpgsql stable security definer set search_path to '' as $q$
declare m __Q__.inbound_mails; roles text[];
begin
  select * into m from __Q__.inbound_mails where id = p_id;
  if m.id is null then return null; end if;
  begin roles := (select array(select jsonb_array_elements_text((select value::jsonb from __P__.app_settings where key = 'mail_drafts')->'alert_roles'))); exception when others then roles := null; end;
  if roles is null or cardinality(roles) = 0 then roles := array['manager']; end if;
  return jsonb_build_object(
    'title', 'Email received, reply drafted',
    'body', left(coalesce(nullif(trim(split_part(m.sender, '<', 1)), ''), m.sender, 'Someone') || ': ' || coalesce(m.subject, '(no subject)') || '. See the drafted reply in Today.', 180),
    'tag', 'mail-' || m.id, 'url', '#today',
    'subs', coalesce((select jsonb_agg(jsonb_build_object('endpoint', p.endpoint, 'p256dh', p.p256dh, 'auth', p.auth))
      from __P__.push_subs p join __P__.staff st on st.id = p.staff_id
      where p.off_at is null and st.active and st.role = any (roles)), '[]'::jsonb));
end $q$;
$f$;
  end if;

  revoke all on function __P__.today_replies(), __P__.mail_draft_seen(uuid) from public, anon;
  grant execute on function __P__.today_replies(), __P__.mail_draft_seen(uuid) to authenticated;
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (306601, 3, 'patch', 'today_replies:306601', $TPL$alter table __P__.rooms add column if not exists room_type text;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406801, 4, 'patch', 'today_replies:406801', $TPL$create or replace function __P__.stay_tidy_apply(p_moves jsonb) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare mv jsonb; s __P__.stays; r_from __P__.rooms; r_to __P__.rooms; n int := 0; skipped text[] := '{}'; who text;
begin
  if not exists (select 1 from __P__.staff x where x.user_id = auth.uid() and x.active and x.role in ('manager','admin','front_desk','resort')) then raise exception 'Not allowed.'; end if;
  if not __Q__.feature('stay_tidy', false) then raise exception 'Switched off in Settings, Features.'; end if;
  for mv in select * from jsonb_array_elements(coalesce(p_moves, '[]'::jsonb)) loop
    select * into s from __P__.stays where id = (mv->>'stay_id')::uuid for update;
    select * into r_to from __P__.rooms where id = (mv->>'room_id')::uuid;
    select * into r_from from __P__.rooms where id = s.room_id;
    select name into who from __P__.customers where id = s.customer_id;
    if s.id is null or r_to.id is null then skipped := skipped || 'a booking that is gone'; continue; end if;
    if s.status <> 'booked' or s.check_in <= __Q__.bkk_today() or s.ical_feed is not null then
      skipped := skipped || (coalesce(who, 'a guest') || ': cannot be moved (arrived, arriving today, or from another site''s calendar)'); continue; end if;
    if coalesce(r_to.room_type, '') = '' or r_to.room_type is distinct from r_from.room_type or not r_to.active then
      skipped := skipped || (coalesce(who, 'a guest') || ': ' || r_to.name || ' is not the same type of room'); continue; end if;
    if exists (select 1 from __P__.stays o where o.room_id = r_to.id and o.id <> s.id and o.status <> 'cancelled' and o.check_in < s.check_out and o.check_out > s.check_in) then
      skipped := skipped || (coalesce(who, 'a guest') || ': ' || r_to.name || ' is no longer free'); continue; end if;
    update __P__.stays set room_id = r_to.id, room_locked = true where id = s.id;
    n := n + 1;
  end loop;
  return jsonb_build_object('moved', n, 'skipped', to_jsonb(skipped));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200071, 11, 'patch', 'today_replies:1200071', $TPL$revoke all on function __P__.stay_tidy_apply(jsonb) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200072, 11, 'patch', 'today_replies:1200072', $TPL$grant execute on function __P__.stay_tidy_apply(jsonb) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'today_replies:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
