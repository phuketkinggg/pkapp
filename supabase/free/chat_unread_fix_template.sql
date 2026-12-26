insert into mf.template (ord, phase, kind, name, sql) values (1009401, 10, 'patch', 'chat_unread_fix:1009401', $TPL$do $$ declare d text; begin
  select pg_get_functiondef('__P__.chat_list()'::regprocedure) into d;
  if position('coalesce(mm.via, '''') <> ''meta''' in d) = 0 then
    d := replace(d, '''unread'', (select count(*) from __P__.chat_messages mm where mm.chat_id = c.id',
      '''unread'', (select count(*) from __P__.chat_messages mm where mm.chat_id = c.id and coalesce(mm.via, '''') <> ''meta''');
    if position('coalesce(mm.via, '''') <> ''meta''' in d) = 0 then raise notice 'chat_list is an older version here, skipped'; else execute d; end if;
  end if;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (410301, 4, 'patch', 'chat_unread_fix:410301', $TPL$create or replace function __P__.chat_read_all(p_kind text default null) returns integer language plpgsql security definer set search_path = '' as $f$
declare n integer;
begin
  if auth.uid() is null then raise exception 'Sign in first.'; end if;
  insert into __P__.chat_reads (user_id, chat_id, read_at)
    select auth.uid(), c.id, now() from __P__.chats c
    where __Q__.chat_can(c.id) and (p_kind is null or p_kind = 'all'
      or (p_kind = 'team' and c.kind not in ('wa','ig','fb','web')) or c.kind = p_kind)
  on conflict (user_id, chat_id) do update set read_at = excluded.read_at;
  get diagnostics n = row_count;
  return n;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202601, 11, 'patch', 'chat_unread_fix:1202601', $TPL$revoke all on function __P__.chat_read_all(text) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1202602, 11, 'patch', 'chat_unread_fix:1202602', $TPL$grant execute on function __P__.chat_read_all(text) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'chat_unread_fix:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
