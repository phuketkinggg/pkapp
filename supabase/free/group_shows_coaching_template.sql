delete from mf.template where name like 'group_shows_coaching:%';
insert into mf.template (ord, phase, kind, name, sql) values (406501, 4, 'patch', 'group_shows_coaching:406501', $TPL$create or replace function __Q__.group_member_coaching() returns trigger language plpgsql security definer set search_path = '' as $f$
begin
  if new.removed or new.added_by is null then return null; end if;
  if tg_op = 'UPDATE' and not coalesce(old.removed, false) then return null; end if;
  if exists (select 1 from __P__.courses k where new.group_id = any (k.group_ids)) then return null; end if;
  update __P__.customers c set coaching = array(select distinct p from unnest(coalesce(c.coaching, private_parts.parts) || array['steps']) p)
  from (select array(select jsonb_array_elements_text(__Q__.coaching_parts(new.customer_id))) parts) private_parts
  where c.id = new.customer_id and not ('steps' = any (coalesce(c.coaching, private_parts.parts)));
  return null;
exception when others then return null;  -- never stop adding someone to a group
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200011, 11, 'patch', 'group_shows_coaching:1200011', $TPL$revoke all on function __Q__.group_member_coaching() from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (904401, 9, 'patch', 'group_shows_coaching:904401', $TPL$do $t$ declare sch text := (select n.nspname from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.oid = '__P__.group_members'::regclass);
begin
  execute format('drop trigger if exists group_member_coaching on %I.group_members', sch);
  execute format('create trigger group_member_coaching after insert or update of removed on %I.group_members for each row execute function __Q__.group_member_coaching()', sch);
end $t$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1004901, 10, 'patch', 'group_shows_coaching:1004901', $TPL$do $b$ begin
  update __P__.customers c set coaching = array(select distinct p from unnest(coalesce(c.coaching, array(select jsonb_array_elements_text(__Q__.coaching_parts(c.id)))) || array['steps']) p)
  where exists (select 1 from __P__.group_members m where m.customer_id = c.id and not m.removed and m.added_by is not null
      and not exists (select 1 from __P__.courses k where m.group_id = any (k.group_ids)))
    and not ('steps' = any (coalesce(c.coaching, array(select jsonb_array_elements_text(__Q__.coaching_parts(c.id))))));
exception when others then raise notice 'skipped: %', sqlerrm;
end $b$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'group_shows_coaching:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
