insert into mf.template (ord, phase, kind, name, sql) values (1010972, 10, 'patch', 'room_request_minibar:1010972', $TPL$do $m$
declare d text; n text;
begin
  if to_regclass('__P__.room_requests') is null then raise notice 'room_requests missing, skipped'; return; end if;

  -- 1. the kind 'minibar'
  alter table __P__.room_requests drop constraint if exists room_requests_kind_check;
  alter table __P__.room_requests add constraint room_requests_kind_check check (kind in ('extra_clean','no_clean','towels','other','minibar'));

  -- 2. guests may ask for a mini bar refill when the business turned it on
  if to_regprocedure('__P__.guest_hk_request(text,integer,text)') is not null then
    d := pg_get_functiondef('__P__.guest_hk_request(text,integer,text)'::regprocedure);
    if position('''minibar''' in d) = 0 then
      n := replace(d, $q$if p_kind not in ('extra_clean','no_clean','towels','other') then raise exception 'That request is not known.'; end if;$q$,
        $q$if p_kind not in ('extra_clean','no_clean','towels','other','minibar') or (p_kind = 'minibar' and not __Q__.feature('guest_minibar_ask', false)) then raise exception 'That request is not known.'; end if;$q$);
      if n = d then raise notice 'guest_hk_request: older version, skipped'; else execute n; end if;
    end if;
  end if;

  -- 3. the desk can add the same request for a guest
  if to_regprocedure('__P__.hk_request_add(uuid,text,integer,text)') is not null then
    d := pg_get_functiondef('__P__.hk_request_add(uuid,text,integer,text)'::regprocedure);
    if position('''minibar''' in d) = 0 then
      n := replace(d, $q$if p_kind not in ('extra_clean','no_clean','towels','other') then raise exception 'That request is not known.'; end if;$q$,
        $q$if p_kind not in ('extra_clean','no_clean','towels','other','minibar') then raise exception 'That request is not known.'; end if;$q$);
      if n = d then raise notice 'hk_request_add: older version, skipped'; else execute n; end if;
    end if;
  end if;
end $m$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010973, 10, 'patch', 'room_request_minibar:1010973', $TPL$do $w$ begin
if to_regclass('__P__.room_requests') is null or to_regclass('__P__.push_subs') is null then raise notice 'room tables missing, skipped'; return; end if;
execute $x$
create or replace function __Q__.room_req_push(p_id uuid) returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare q __P__.room_requests; room text; roles text[]; what text;
begin
  if not __Q__.feature('room_request_push', true) then return null; end if;
  select * into q from __P__.room_requests where id = p_id;
  if q.id is null or q.source <> 'guest' or q.status <> 'open' then return null; end if;
  select name into room from __P__.rooms where id = q.room_id;
  what := case q.kind
    when 'extra_clean' then 'Please clean the room today'
    when 'no_clean' then 'No clean today, please'
    when 'towels' then coalesce(q.qty, 1) || ' more towel' || case when coalesce(q.qty, 1) > 1 then 's' else '' end
    when 'minibar' then 'Mini bar refill, please'
    else coalesce(q.note, 'Something else') end;
  roles := coalesce((select array(select jsonb_array_elements_text(a.value::jsonb)) from __P__.app_settings a where a.key = 'room_request_push_roles' and a.value ~ '^\s*\['),
    array['housekeeping','resort','front_desk','manager']);
  return jsonb_build_object(
    'title', coalesce(room, 'A room') || ': guest request',
    'body', left(what, 180),
    'tag', 'roomreq-' || q.id, 'url', '#housekeeping',
    'subs', coalesce((select jsonb_agg(jsonb_build_object('endpoint', p.endpoint, 'p256dh', p.p256dh, 'auth', p.auth))
      from __P__.push_subs p join __P__.staff st on st.id = p.staff_id
      where p.off_at is null and st.active and st.role = any (roles)), '[]'::jsonb));
end $f$;
$x$;
end $w$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010974, 10, 'patch', 'room_request_minibar:1010974', $TPL$do $w$ begin if to_regprocedure('__Q__.room_req_push(uuid)') is not null then revoke all on function __Q__.room_req_push(uuid) from public, anon, authenticated; end if; end $w$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010975, 10, 'patch', 'room_request_minibar:1010975', $TPL$do $m$
declare d text; n text;
begin
  if to_regprocedure('__P__.push_targets(text,uuid)') is null or to_regclass('__P__.push_subs') is null then raise notice 'push_targets missing, skipped'; return; end if;
  d := pg_get_functiondef('__P__.push_targets(text,uuid)'::regprocedure);
  if position('room_req' in d) = 0 then
    n := replace(d, $q$if p_kind <> 'arrival' then return null; end if;$q$,
      $q$if p_kind = 'room_req' then return __Q__.room_req_push(p_id); end if;
  if p_kind <> 'arrival' then return null; end if;$q$);
    if n = d then raise notice 'push_targets: older version, skipped'; else execute n; end if;
  end if;
end $m$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411972, 4, 'patch', 'room_request_minibar:411972', $TPL$create or replace function __Q__.room_req_send() returns trigger language plpgsql security definer set search_path to '' as $f$
declare tok text; base text;
begin
  if new.source is distinct from 'guest' then return null; end if;
  if not __Q__.feature('room_request_push', true) then return null; end if;
  select value into tok from __Q__.sync_settings where key = 'sync_token';
  select value into base from __Q__.sync_settings where key = 'functions_url';
  if tok is null then return null; end if;
  perform net.http_post(url := coalesce(base, 'https://jijnshwduhgegacfvpkh.supabase.co/functions/v1') || '/chat',
    body := jsonb_build_object('mode', 'push', 'kind', 'room_req', 'id', new.id),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-sync-token', tok));
  return null;
exception when others then return null;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (906712, 9, 'patch', 'room_request_minibar:906712', $TPL$do $m$ begin
  if to_regclass('__P__.room_requests') is not null then
    drop trigger if exists room_requests_push on __P__.room_requests;
    create trigger room_requests_push after insert on __P__.room_requests for each row execute function __Q__.room_req_send();
  end if;
end $m$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'room_request_minibar:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
