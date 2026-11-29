-- Adding someone to a group shows it to them (feature coach_choose).
-- With coaching chosen per customer, a group only shows in the customer's app when they have Steps and habits.
-- Now, when the team adds a person to a group by hand, Steps and habits is turned on for them, so they see it straight away.
-- Groups everyone joins by themselves (auto join) and course groups do not change anyone's coaching.

create or replace function private.group_member_coaching() returns trigger language plpgsql security definer set search_path = '' as $f$
begin
  if new.removed or new.added_by is null then return null; end if;
  if tg_op = 'UPDATE' and not coalesce(old.removed, false) then return null; end if;
  if exists (select 1 from public.courses k where new.group_id = any (k.group_ids)) then return null; end if;
  update public.customers c set coaching = array(select distinct p from unnest(coalesce(c.coaching, private_parts.parts) || array['steps']) p)
  from (select array(select jsonb_array_elements_text(private.coaching_parts(new.customer_id))) parts) private_parts
  where c.id = new.customer_id and not ('steps' = any (coalesce(c.coaching, private_parts.parts)));
  return null;
exception when others then return null;  -- never stop adding someone to a group
end $f$;
revoke all on function private.group_member_coaching() from public, anon, authenticated;

do $t$ declare sch text := (select n.nspname from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.oid = 'public.group_members'::regclass);
begin
  execute format('drop trigger if exists group_member_coaching on %I.group_members', sch);
  execute format('create trigger group_member_coaching after insert or update of removed on %I.group_members for each row execute function private.group_member_coaching()', sch);
end $t$;

-- people the team already added to a group by hand, who could not see it
do $b$ begin
  update public.customers c set coaching = array(select distinct p from unnest(coalesce(c.coaching, array(select jsonb_array_elements_text(private.coaching_parts(c.id)))) || array['steps']) p)
  where exists (select 1 from public.group_members m where m.customer_id = c.id and not m.removed and m.added_by is not null
      and not exists (select 1 from public.courses k where m.group_id = any (k.group_ids)))
    and not ('steps' = any (coalesce(c.coaching, array(select jsonb_array_elements_text(private.coaching_parts(c.id))))));
exception when others then raise notice 'skipped: %', sqlerrm;
end $b$;

notify pgrst, 'reload schema';
