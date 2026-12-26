-- Messages: the business's own replies sent from the Instagram, Facebook or WhatsApp app (via 'meta') no longer count as unread,
-- and "Mark all read" for one channel or all (chat_read_all).

do $$ declare d text; begin
  select pg_get_functiondef('public.chat_list()'::regprocedure) into d;
  if position('coalesce(mm.via, '''') <> ''meta''' in d) = 0 then
    d := replace(d, '''unread'', (select count(*) from public.chat_messages mm where mm.chat_id = c.id',
      '''unread'', (select count(*) from public.chat_messages mm where mm.chat_id = c.id and coalesce(mm.via, '''') <> ''meta''');
    if position('coalesce(mm.via, '''') <> ''meta''' in d) = 0 then raise notice 'chat_list is an older version here, skipped'; else execute d; end if;
  end if;
end $$;

create or replace function public.chat_read_all(p_kind text default null) returns integer language plpgsql security definer set search_path = '' as $f$
declare n integer;
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  insert into public.chat_reads (user_id, chat_id, read_at)
    select auth.uid(), c.id, now() from public.chats c
    where private.chat_can(c.id) and (p_kind is null or p_kind = 'all'
      or (p_kind = 'team' and c.kind not in ('wa','ig','fb','web')) or c.kind = p_kind)
  on conflict (user_id, chat_id) do update set read_at = excluded.read_at;
  get diagnostics n = row_count;
  return n;
end $f$;
revoke all on function public.chat_read_all(text) from public, anon;
grant execute on function public.chat_read_all(text) to authenticated;
notify pgrst, 'reload schema';
