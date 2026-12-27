-- Automatic messages, more ways (feature auto_msgs): any number of messages per group, each with its own time and conditions.
-- Times: booked (after they book), before (hours before it starts or they arrive), after_start (hours after it starts or they arrive),
-- before_end (hours before it ends or they leave), after (hours after it ends or they leave).
-- Conditions (only_if): last (nothing more of this kind booked after it, and no privates left in a pack), no_package (no package running then,
-- for members and long term customers), no_stay (not staying in a room then), first (their first booking of this kind).

alter table public.auto_steps drop constraint if exists auto_steps_trigger_check;
alter table public.auto_steps add constraint auto_steps_trigger_check check (trigger in ('booked','before','after','after_start','before_end'));
alter table public.auto_steps add column if not exists only_if text[] not null default '{}';

create or replace function public.auto_due() returns jsonb language plpgsql security definer set search_path to '' as $f$
declare out jsonb;
begin
  perform private.auto_tag_run();
  with bk as (select * from private.auto_bookings())
  select coalesce(jsonb_agg(jsonb_build_object('step_id', st.id, 'flow', f.name, 'channel', f.channel, 'customer_id', cu.id, 'ref', b.ref, 'trigger', st.trigger,
      'name', split_part(btrim(coalesce(cu.name, '')), ' ', 1), 'full_name', cu.name, 'email', cu.email,
      'phone', coalesce((select ch.social_id from public.chats ch where ch.kind = 'wa' and ch.customer_id = cu.id order by ch.last_at desc nulls last limit 1), private.wa_number(cu.phone, (select private.wa_remind_cfg()->>'cc'))),
      'subject', st.subject, 'body', st.body, 'wa_template', st.wa_template, 'wa_params', to_jsonb(st.wa_params),
      'date', to_char(b.start_at at time zone 'Asia/Bangkok', 'FMDay DD FMMonth'), 'time', to_char(b.start_at at time zone 'Asia/Bangkok', 'HH24:MI'), 'what', b.what)), '[]'::jsonb)
  into out
  from public.auto_flows f
  join public.auto_steps st on st.flow_id = f.id and st.active
  join bk b on b.kind = f.kind
  join public.customers cu on cu.id = b.customer_id and coalesce(cu.tags, '{}') @> array[lower(f.tag)] and not coalesce(cu.is_agency, false)
  where f.active and b.created_at > greatest(f.created_at, st.active_since)
    and (st.trigger <> 'after' or cu.marketing_ok is distinct from false)
    and case st.trigger
      when 'booked' then now() >= b.created_at + make_interval(mins => greatest(10, st.hours * 60)) and now() < b.start_at
      when 'before' then now() >= b.start_at - make_interval(hours => st.hours) and now() < b.start_at
      when 'after_start' then now() >= b.start_at + make_interval(hours => st.hours) and now() < least(b.end_at, b.start_at + make_interval(hours => st.hours + 48))
      when 'before_end' then now() >= b.end_at - make_interval(hours => st.hours) and now() < b.end_at
      else now() >= b.end_at + make_interval(hours => st.hours) and now() < b.end_at + make_interval(hours => st.hours + 48) end
    -- conditions
    and (not ('last' = any (st.only_if)) or (
      not exists (select 1 from bk b2 where b2.kind = b.kind and b2.customer_id = b.customer_id and b2.ref <> b.ref and b2.start_at > b.start_at)
      and (b.kind <> 'private' or not exists (select 1 from public.purchases u where u.customer_id = cu.id and 'Privates' = any (u.covers) and u.visit_limit is not null
        and not coalesce(u.cancelled, false) and (u.expires_on is null or u.expires_on >= (b.start_at at time zone 'Asia/Bangkok')::date)
        and (select count(*) from public.privates x where x.purchase_id = u.id and x.status <> 'cancelled') + coalesce(u.used_before, 0) < u.visit_limit))))
    and (not ('no_package' = any (st.only_if)) or not exists (select 1 from public.purchases u where u.customer_id = cu.id and not coalesce(u.cancelled, false)
      and u.id is distinct from (case when b.kind = 'package' then b.ref end)
      and not ('Privates' = any (coalesce(u.covers, '{}')) and u.visit_limit is not null)
      and coalesce(u.starts_on, u.purchased_on) <= (b.start_at at time zone 'Asia/Bangkok')::date
      and coalesce(u.expires_on, coalesce(u.starts_on, u.purchased_on) + coalesce(u.duration_days, 1)) >= (b.start_at at time zone 'Asia/Bangkok')::date))
    and (not ('no_stay' = any (st.only_if)) or b.kind = 'stay' or not exists (select 1 from public.stays s where s.customer_id = cu.id and coalesce(s.status, '') <> 'cancelled'
      and s.check_in <= (b.start_at at time zone 'Asia/Bangkok')::date and s.check_out >= (b.start_at at time zone 'Asia/Bangkok')::date))
    and (not ('first' = any (st.only_if)) or not exists (select 1 from public.privates x where b.kind = 'private' and x.customer_id = cu.id and x.id <> b.ref and x.status <> 'cancelled'
      and (x.date + x.start_time) < (b.start_at at time zone 'Asia/Bangkok')))
    and not exists (select 1 from private.auto_sent x where x.step_id = st.id and x.customer_id = cu.id and x.ref = b.ref)
  limit 100;
  return out;
end $f$;

-- save one group's messages: {id?, name, tag, kind, channel, active, steps:[{id?, trigger, hours, only_if, subject, body, active}]}; {delete:true} removes it
create or replace function public.auto_save(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $f$
declare fid uuid := nullif(p->>'id','')::uuid; s jsonb; keep uuid[] := '{}'; sid uuid; i int := 0; v_only text[];
begin
  if not exists (select 1 from public.staff x where x.user_id = auth.uid() and x.active and x.role = 'manager') then raise exception 'Only a manager can change this.'; end if;
  if coalesce((p->>'delete')::boolean, false) then delete from public.auto_flows where id = fid; return fid; end if;
  if coalesce(btrim(p->>'name'), '') = '' or coalesce(btrim(p->>'tag'), '') = '' then raise exception 'Give it a name and a tag.'; end if;
  if fid is null then
    insert into public.auto_flows (name, tag, kind, channel, active) values (btrim(p->>'name'), lower(btrim(p->>'tag')), coalesce(p->>'kind','stay'), coalesce(p->>'channel','wa_else_email'), coalesce((p->>'active')::boolean, false)) returning id into fid;
  else
    update public.auto_flows set name = btrim(p->>'name'), tag = lower(btrim(p->>'tag')), kind = coalesce(p->>'kind', kind), channel = coalesce(p->>'channel', channel),
      active = coalesce((p->>'active')::boolean, active) where id = fid;
  end if;
  if p ? 'steps' then
  for s in select * from jsonb_array_elements(coalesce(p->'steps', '[]'::jsonb)) loop
    i := i + 1; sid := nullif(s->>'id','')::uuid;
    v_only := coalesce((select array_agg(x) from jsonb_array_elements_text(case when jsonb_typeof(s->'only_if') = 'array' then s->'only_if' else '[]'::jsonb end) x
      where x in ('last','no_package','no_stay','first')), '{}');
    if coalesce(s->>'trigger','booked') not in ('booked','before','after','after_start','before_end') then raise exception 'Choose when the message goes.'; end if;
    if sid is not null and exists (select 1 from public.auto_steps where id = sid and flow_id = fid) then
      update public.auto_steps set ord = i, trigger = coalesce(s->>'trigger', trigger), hours = greatest(0, least(2000, coalesce((s->>'hours')::int, 0))), only_if = v_only,
        subject = nullif(btrim(s->>'subject'), ''), body = coalesce(s->>'body', ''),
        wa_template = case when body is distinct from coalesce(s->>'body', '') or trigger is distinct from coalesce(s->>'trigger', trigger) then null else wa_template end,
        wa_params = case when body is distinct from coalesce(s->>'body', '') or trigger is distinct from coalesce(s->>'trigger', trigger) then null else wa_params end,
        active_since = case when not active and coalesce((s->>'active')::boolean, true) then now() else active_since end,
        active = coalesce((s->>'active')::boolean, true) where id = sid;
    else
      insert into public.auto_steps (flow_id, ord, trigger, hours, only_if, subject, body, active) values (fid, i, coalesce(s->>'trigger','booked'), greatest(0, least(2000, coalesce((s->>'hours')::int, 0))), v_only,
        nullif(btrim(s->>'subject'), ''), coalesce(s->>'body', ''), coalesce((s->>'active')::boolean, true)) returning id into sid;
    end if;
    keep := keep || sid;
  end loop;
  delete from public.auto_steps where flow_id = fid and not (id = any(keep));
  end if;
  return fid;
end $f$;
notify pgrst, 'reload schema';
