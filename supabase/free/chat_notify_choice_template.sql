insert into mf.template (ord, phase, kind, name, sql) values (310101, 3, 'patch', 'chat_notify_choice:310101', $TPL$create table if not exists __P__.chat_mutes (
  user_id uuid primary key references auth.users(id) on delete cascade,
  muted text[] not null default '{}',
  updated_at timestamptz not null default now()
);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (310102, 3, 'patch', 'chat_notify_choice:310102', $TPL$alter table __P__.chat_mutes enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202401, 11, 'patch', 'chat_notify_choice:1202401', $TPL$revoke all on __P__.chat_mutes from anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410101, 4, 'patch', 'chat_notify_choice:410101', $TPL$create or replace function __Q__.chat_channel(p_kind text) returns text language sql immutable set search_path = '' as $f$
  select case when p_kind in ('wa','ig','fb','web') then p_kind else 'team' end
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410102, 4, 'patch', 'chat_notify_choice:410102', $TPL$create or replace function __Q__.chat_muted(p_user uuid, p_kind text) returns boolean language sql stable security definer set search_path = '' as $f$
  select __Q__.feature('chat_notify_choice', true) and coalesce((select __Q__.chat_channel(p_kind) = any(muted) from __P__.chat_mutes where user_id = p_user), false)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410103, 4, 'patch', 'chat_notify_choice:410103', $TPL$create or replace function __P__.chat_notify_mine() returns jsonb language plpgsql stable security definer set search_path = '' as $f$
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  return jsonb_build_object('muted', coalesce((select to_jsonb(muted) from __P__.chat_mutes where user_id = auth.uid()), '[]'::jsonb));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410104, 4, 'patch', 'chat_notify_choice:410104', $TPL$create or replace function __P__.chat_notify_set(p_muted text[]) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare m text[];
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  select coalesce(array_agg(distinct x), '{}') into m from unnest(coalesce(p_muted, '{}')) x where x in ('wa','ig','fb','web','team');
  insert into __P__.chat_mutes(user_id, muted, updated_at) values (auth.uid(), m, now())
    on conflict (user_id) do update set muted = excluded.muted, updated_at = now();
  return jsonb_build_object('muted', to_jsonb(m));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202402, 11, 'patch', 'chat_notify_choice:1202402', $TPL$revoke all on function __P__.chat_notify_mine() from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202403, 11, 'patch', 'chat_notify_choice:1202403', $TPL$revoke all on function __P__.chat_notify_set(text[]) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202404, 11, 'patch', 'chat_notify_choice:1202404', $TPL$grant execute on function __P__.chat_notify_mine() to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202405, 11, 'patch', 'chat_notify_choice:1202405', $TPL$grant execute on function __P__.chat_notify_set(text[]) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1009201, 10, 'patch', 'chat_notify_choice:1009201', $TPL$do $$ declare d text; begin
  select pg_get_functiondef('__P__.web_push_targets(uuid)'::regprocedure) into d;
  if position('chat_muted' in d) = 0 then
    d := replace(d, '  where p.off_at is null and coalesce(s.active, true)',
      '  where p.off_at is null and coalesce(s.active, true)' || chr(10) || '    and not __Q__.chat_muted(p.user_id, coalesce((select c.kind from __P__.chats c where c.id = p_chat), ''web''))');
    if position('chat_muted' in d) = 0 then raise notice 'web_push_targets is an older version here, skipped'; else execute d; end if;
  end if;
exception when undefined_function then raise notice 'no web_push_targets here, skipped';
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1009202, 10, 'patch', 'chat_notify_choice:1009202', $TPL$do $$ declare d text; begin
  select pg_get_functiondef('__P__.chat_push_targets(uuid)'::regprocedure) into d;
  if position('chat_muted' in d) = 0 then
    d := replace(d, '  ) q where u is not null and', '  ) q where u is not null and not __Q__.chat_muted(q.u, c.kind) and');
    if position('chat_muted' in d) = 0 then raise notice 'chat_push_targets is an older version here, skipped'; else execute d; end if;
  end if;
exception when undefined_function then raise notice 'no chat_push_targets here, skipped';
end $$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'chat_notify_choice:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
