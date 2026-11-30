delete from mf.template where name like 'mail_drafts:%';
insert into mf.template (ord, phase, kind, name, sql) values (1005301, 10, 'patch', 'mail_drafts:1005301', $TPL$do $p$
begin
  if to_regclass('__Q__.inbound_mails') is null or not exists (select 1 from pg_attribute where attrelid = to_regclass('__Q__.inbound_mails') and attname = 'msg_id' and not attisdropped) then
    raise notice 'no inbox emails here (needs ai_mail.sql), skipped'; return; end if;
  alter table __Q__.inbound_mails add column if not exists draft text;
  alter table __Q__.inbound_mails add column if not exists draft_state text;   -- null: not looked at, skip, ready, made, answered, error
  alter table __Q__.inbound_mails add column if not exists draft_note text;
  alter table __Q__.inbound_mails add column if not exists draft_at timestamptz;
  create index if not exists inbound_mails_draft on __Q__.inbound_mails (draft_state) where draft_state = 'ready';
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005302, 10, 'patch', 'mail_drafts:1005302', $TPL$do $p$
begin
  if to_regclass('__Q__.inbound_mails') is null or not exists (select 1 from pg_attribute where attrelid = to_regclass('__Q__.inbound_mails') and attname = 'msg_id' and not attisdropped) then return; end if;

  -- keep an email: also the team's own sent emails (kind sent), which teach the AI how the team writes
  execute $f$
create or replace function __P__.inbound_mail_save(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $q$
declare v uuid; k text := case when p->>'kind' in ('inbox','sent') then p->>'kind' else 'booking' end; at timestamptz;
begin
  begin at := nullif(p->>'at','')::timestamptz; exception when others then at := null; end;
  insert into __Q__.inbound_mails(via, sender, subject, body, confirm_link, kind, mail_to, msg_id, thread_id, sent_at)
  values (left(coalesce(p->>'via','forward'),20), left(p->>'from',200), left(p->>'subject',300), left(p->>'text',60000),
          substring(coalesce(p->>'text','') from '(https://mail[-a-z]*\.google\.com/mail/[^\s<>"]+)'),
          k, left(p->>'to',300), nullif(left(p->>'msg_id',200),''), nullif(left(p->>'thread',200),''), at)
  on conflict (msg_id) where msg_id is not null do nothing
  returning id into v;
  if k in ('inbox','sent') then delete from __Q__.inbound_mails where kind in ('inbox','sent') and received_at < now() - interval '90 days'; end if;
  return v;
end $q$;
$f$;

  -- what the AI needs to write one reply: the email, the rest of its thread, the facts and how the team writes
  execute $f$
create or replace function __P__.mail_draft_ctx(p_id uuid) returns jsonb language plpgsql stable security definer set search_path to '' as $q$
declare m __Q__.inbound_mails; cfg jsonb; rc jsonb := '{}'::jsonb;
begin
  select * into m from __Q__.inbound_mails where id = p_id;
  if m.id is null then return null; end if;
  begin cfg := (select value::jsonb from __P__.app_settings where key = 'mail_drafts'); exception when others then cfg := null; end;
  cfg := coalesce(cfg, '{}'::jsonb);
  if to_regprocedure('__Q__.ai_reply_cfg()') is not null then execute 'select __Q__.ai_reply_cfg()' into rc; end if;
  return jsonb_build_object(
    'go', __Q__.feature('ai_mail_drafts', false) and __Q__.feature('ai_mail', false) and m.kind = 'inbox' and m.draft_state is null,
    'mail', jsonb_build_object('from', m.sender, 'to', m.mail_to, 'subject', m.subject, 'text', left(m.body, 20000), 'at', coalesce(m.sent_at, m.received_at)),
    'thread', (select coalesce(jsonb_agg(jsonb_build_object('ours', x.kind = 'sent', 'from', x.sender, 'at', coalesce(x.sent_at, x.received_at), 'text', left(x.body, 4000)) order by coalesce(x.sent_at, x.received_at)), '[]'::jsonb)
               from __Q__.inbound_mails x where m.thread_id is not null and x.thread_id = m.thread_id and x.id <> m.id),
    'answered', exists (select 1 from __Q__.inbound_mails x where m.thread_id is not null and x.thread_id = m.thread_id and x.kind = 'sent' and coalesce(x.sent_at, x.received_at) > coalesce(m.sent_at, m.received_at)),
    'examples', (select coalesce(jsonb_agg(jsonb_build_object('subject', s.subject, 'text', left(s.body, 1500))), '[]'::jsonb)
                 from (select * from __Q__.inbound_mails where kind = 'sent' and length(body) > 40 order by received_at desc limit 12) s),
    'business', __Q__.biz_main(), 'stay', __Q__.biz_stay(),
    'site', coalesce(nullif(cfg->>'site', ''), nullif(rc->>'site', ''), ''),
    'notes', concat_ws(E'\n', nullif(cfg->>'notes', ''), nullif(rc->>'notes', '')),
    'contact', (select value from __P__.app_settings where key = 'contact_info'),
    'learned', (select value from __P__.app_settings where key = 'ai_learned'),
    'packages', (select coalesce(jsonb_agg(jsonb_build_object('name', p.name, 'thb', p.price_thb, 'days', p.duration_days, 'visits', p.visit_limit, 'covers', p.covers,
                   'who', p.audience, 'notes', left(coalesce(p.notes, ''), 200)) order by p.price_thb), '[]'::jsonb) from __P__.packages p where p.active),
    'classes', (select coalesce(jsonb_agg(jsonb_build_object('day', k.day, 'from', to_char(k.start_time, 'HH24:MI'), 'to', to_char(k.end_time, 'HH24:MI'), 'title', coalesce(k.title, k.discipline)) order by k.day, k.start_time), '[]'::jsonb)
                from __P__.classes k));
end $q$;
$f$;

  -- the AI's answer: a draft (ready), or why there is none (skip: not a question for us, a newsletter, already answered)
  execute $f$
create or replace function __P__.mail_draft_set(p_id uuid, p_state text, p_draft text, p_note text) returns void language sql security definer set search_path to '' as $q$
  update __Q__.inbound_mails set draft_state = p_state, draft = nullif(left(coalesce(p_draft, ''), 20000), ''), draft_note = left(p_note, 300), draft_at = now()
  where id = p_id and (draft_state is null or p_state <> 'ready');
$q$;
$f$;

  -- the Gmail script asks for drafts to put in Gmail
  execute $f$
create or replace function __P__.mail_drafts_ready() returns jsonb language sql stable security definer set search_path to '' as $q$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'msg_id', msg_id, 'thread', thread_id, 'body', draft) order by received_at), '[]'::jsonb)
  from (select * from __Q__.inbound_mails where draft_state = 'ready' and msg_id is not null and draft_at > now() - interval '3 days' order by received_at limit 20) m;
$q$;
$f$;

  -- the Gmail script made the draft (or found the email already answered): the owner gets an alert for each new draft
  execute $f$
create or replace function __P__.mail_drafted(p_id uuid, p_state text) returns void language plpgsql security definer set search_path to '' as $q$
declare tok text; base text;
begin
  update __Q__.inbound_mails set draft_state = case when p_state in ('made','answered','error') then p_state else 'made' end where id = p_id and draft_state = 'ready';
  if not found or p_state <> 'made' then return; end if;
  if to_regclass('__Q__.sync_settings') is null then return; end if;
  select value into tok from __Q__.sync_settings where key = 'sync_token';
  select value into base from __Q__.sync_settings where key = 'functions_url';
  perform net.http_post(url := coalesce(base, 'https://jijnshwduhgegacfvpkh.supabase.co/functions/v1') || '/chat',
    body := jsonb_build_object('mode', 'push', 'kind', 'mail_draft', 'id', p_id),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-sync-token', coalesce(tok, '')));
exception when others then return;
end $q$;
$f$;

  -- who gets the alert: managers, and the roles in mail_drafts alert_roles (default managers only)
  execute $f$
create or replace function __Q__.mail_draft_push(p_id uuid) returns jsonb language plpgsql stable security definer set search_path to '' as $q$
declare m __Q__.inbound_mails; roles text[];
begin
  select * into m from __Q__.inbound_mails where id = p_id;
  if m.id is null then return null; end if;
  begin roles := (select array(select jsonb_array_elements_text((select value::jsonb from __P__.app_settings where key = 'mail_drafts')->'alert_roles'))); exception when others then roles := null; end;
  if roles is null or cardinality(roles) = 0 then roles := array['manager']; end if;
  return jsonb_build_object(
    'title', 'Draft reply ready in Gmail',
    'body', left(coalesce(nullif(trim(split_part(m.sender, '<', 1)), ''), m.sender, 'Someone') || ': ' || coalesce(m.subject, '(no subject)') || '. Starred and labelled AI draft. Check it and send.', 180),
    'tag', 'mail-' || m.id, 'url', '',
    'subs', coalesce((select jsonb_agg(jsonb_build_object('endpoint', p.endpoint, 'p256dh', p.p256dh, 'auth', p.auth))
      from __P__.push_subs p join __P__.staff st on st.id = p.staff_id
      where p.off_at is null and st.active and st.role = any (roles)), '[]'::jsonb));
end $q$;
$f$;
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005303, 10, 'patch', 'mail_drafts:1005303', $TPL$do $p$
begin
  if to_regprocedure('__P__.mail_draft_ctx(uuid)') is null then return; end if;
  revoke all on function __P__.mail_draft_ctx(uuid), __P__.mail_draft_set(uuid, text, text, text), __P__.mail_drafts_ready(), __P__.mail_drafted(uuid, text), __Q__.mail_draft_push(uuid) from public, anon, authenticated;
  grant execute on function __P__.mail_draft_ctx(uuid), __P__.mail_draft_set(uuid, text, text, text), __P__.mail_drafts_ready(), __P__.mail_drafted(uuid, text) to service_role;
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005304, 10, 'patch', 'mail_drafts:1005304', $TPL$do $p$
declare s text; f regprocedure := to_regprocedure('__P__.push_targets(text,uuid)');
begin
  if f is null or to_regprocedure('__Q__.mail_draft_push(uuid)') is null then raise notice 'push_targets not here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('mail_draft' in s) > 0 then return; end if;
  if position('if p_kind = ''grade'' then' in s) = 0 then raise notice 'push_targets is an older version, skipped'; return; end if;
  s := replace(s, 'if p_kind = ''grade'' then', 'if p_kind = ''mail_draft'' then return __Q__.mail_draft_push(p_id); end if;
  if p_kind = ''grade'' then');
  execute s;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'mail_drafts:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
