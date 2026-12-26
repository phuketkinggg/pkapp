-- Message notifications by channel (feature chat_notify_choice): each person picks which messages buzz their phone:
-- WhatsApp, Instagram, Messenger, website chat, and team and group chats. Everything is on until they turn it off.
-- Who receives each channel at all is still set by the business (Messages, Channels and settings: who answers each channel).

create table if not exists public.chat_mutes (
  user_id uuid primary key references auth.users(id) on delete cascade,
  muted text[] not null default '{}',
  updated_at timestamptz not null default now()
);
alter table public.chat_mutes enable row level security;
revoke all on public.chat_mutes from anon, authenticated;

-- the channel of a chat: wa, ig, fb, web, or team for everything else
create or replace function private.chat_channel(p_kind text) returns text language sql immutable set search_path = '' as $f$
  select case when p_kind in ('wa','ig','fb','web') then p_kind else 'team' end
$f$;

create or replace function private.chat_muted(p_user uuid, p_kind text) returns boolean language sql stable security definer set search_path = '' as $f$
  select private.feature('chat_notify_choice', true) and coalesce((select private.chat_channel(p_kind) = any(muted) from public.chat_mutes where user_id = p_user), false)
$f$;

create or replace function public.chat_notify_mine() returns jsonb language plpgsql stable security definer set search_path = '' as $f$
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  return jsonb_build_object('muted', coalesce((select to_jsonb(muted) from public.chat_mutes where user_id = auth.uid()), '[]'::jsonb));
end $f$;

create or replace function public.chat_notify_set(p_muted text[]) returns jsonb language plpgsql security definer set search_path = '' as $f$
declare m text[];
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  select coalesce(array_agg(distinct x), '{}') into m from unnest(coalesce(p_muted, '{}')) x where x in ('wa','ig','fb','web','team');
  insert into public.chat_mutes(user_id, muted, updated_at) values (auth.uid(), m, now())
    on conflict (user_id) do update set muted = excluded.muted, updated_at = now();
  return jsonb_build_object('muted', to_jsonb(m));
end $f$;

revoke all on function public.chat_notify_mine() from public, anon;
revoke all on function public.chat_notify_set(text[]) from public, anon;
grant execute on function public.chat_notify_mine() to authenticated;
grant execute on function public.chat_notify_set(text[]) to authenticated;

-- website, Facebook, Instagram and WhatsApp messages: leave out the people who muted that channel
do $$ declare d text; begin
  select pg_get_functiondef('public.web_push_targets(uuid)'::regprocedure) into d;
  if position('chat_muted' in d) = 0 then
    d := replace(d, '  where p.off_at is null and coalesce(s.active, true)',
      '  where p.off_at is null and coalesce(s.active, true)' || chr(10) || '    and not private.chat_muted(p.user_id, coalesce((select c.kind from public.chats c where c.id = p_chat), ''web''))');
    if position('chat_muted' in d) = 0 then raise notice 'web_push_targets is an older version here, skipped'; else execute d; end if;
  end if;
exception when undefined_function then raise notice 'no web_push_targets here, skipped';
end $$;

-- team, group, coach and desk chats: the same
do $$ declare d text; begin
  select pg_get_functiondef('public.chat_push_targets(uuid)'::regprocedure) into d;
  if position('chat_muted' in d) = 0 then
    d := replace(d, '  ) q where u is not null and', '  ) q where u is not null and not private.chat_muted(q.u, c.kind) and');
    if position('chat_muted' in d) = 0 then raise notice 'chat_push_targets is an older version here, skipped'; else execute d; end if;
  end if;
exception when undefined_function then raise notice 'no chat_push_targets here, skipped';
end $$;

notify pgrst, 'reload schema';
