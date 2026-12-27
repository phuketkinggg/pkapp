insert into mf.template (ord, phase, kind, name, sql) values (311401, 3, 'patch', 'auto_more:311401', $TPL$alter table __P__.auto_steps drop constraint if exists auto_steps_trigger_check;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (311402, 3, 'patch', 'auto_more:311402', $TPL$alter table __P__.auto_steps add constraint auto_steps_trigger_check check (trigger in ('booked','before','after','after_start','before_end'));$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (311403, 3, 'patch', 'auto_more:311403', $TPL$alter table __P__.auto_steps add column if not exists only_if text[] not null default '{}';$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411401, 4, 'patch', 'auto_more:411401', $TPL$create or replace function __P__.auto_due() returns jsonb language plpgsql security definer set search_path to '' as $f$
declare out jsonb;
begin
  perform __Q__.auto_tag_run();
  with bk as (select * from __Q__.auto_bookings())
  select coalesce(jsonb_agg(jsonb_build_object('step_id', st.id, 'flow', f.name, 'channel', f.channel, 'customer_id', cu.id, 'ref', b.ref, 'trigger', st.trigger,
      'name', split_part(btrim(coalesce(cu.name, '')), ' ', 1), 'full_name', cu.name, 'email', cu.email,
      'phone', coalesce((select ch.social_id from __P__.chats ch where ch.kind = 'wa' and ch.customer_id = cu.id order by ch.last_at desc nulls last limit 1), __Q__.wa_number(cu.phone, (select __Q__.wa_remind_cfg()->>'cc'))),
      'subject', st.subject, 'body', st.body, 'wa_template', st.wa_template, 'wa_params', to_jsonb(st.wa_params),
      'date', to_char(b.start_at at time zone 'Asia/Bangkok', 'FMDay DD FMMonth'), 'time', to_char(b.start_at at time zone 'Asia/Bangkok', 'HH24:MI'), 'what', b.what)), '[]'::jsonb)
  into out
  from __P__.auto_flows f
  join __P__.auto_steps st on st.flow_id = f.id and st.active
  join bk b on b.kind = f.kind
  join __P__.customers cu on cu.id = b.customer_id and coalesce(cu.tags, '{}') @> array[lower(f.tag)] and not coalesce(cu.is_agency, false)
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
      and (b.kind <> 'private' or not exists (select 1 from __P__.purchases u where u.customer_id = cu.id and 'Privates' = any (u.covers) and u.visit_limit is not null
        and not coalesce(u.cancelled, false) and (u.expires_on is null or u.expires_on >= (b.start_at at time zone 'Asia/Bangkok')::date)
        and (select count(*) from __P__.privates x where x.purchase_id = u.id and x.status <> 'cancelled') + coalesce(u.used_before, 0) < u.visit_limit))))
    and (not ('no_package' = any (st.only_if)) or not exists (select 1 from __P__.purchases u where u.customer_id = cu.id and not coalesce(u.cancelled, false)
      and u.id is distinct from (case when b.kind = 'package' then b.ref end)
      and not ('Privates' = any (coalesce(u.covers, '{}')) and u.visit_limit is not null)
      and coalesce(u.starts_on, u.purchased_on) <= (b.start_at at time zone 'Asia/Bangkok')::date
      and coalesce(u.expires_on, coalesce(u.starts_on, u.purchased_on) + coalesce(u.duration_days, 1)) >= (b.start_at at time zone 'Asia/Bangkok')::date))
    and (not ('no_stay' = any (st.only_if)) or b.kind = 'stay' or not exists (select 1 from __P__.stays s where s.customer_id = cu.id and coalesce(s.status, '') <> 'cancelled'
      and s.check_in <= (b.start_at at time zone 'Asia/Bangkok')::date and s.check_out >= (b.start_at at time zone 'Asia/Bangkok')::date))
    and (not ('first' = any (st.only_if)) or not exists (select 1 from __P__.privates x where b.kind = 'private' and x.customer_id = cu.id and x.id <> b.ref and x.status <> 'cancelled'
      and (x.date + x.start_time) < (b.start_at at time zone 'Asia/Bangkok')))
    and not exists (select 1 from __Q__.auto_sent x where x.step_id = st.id and x.customer_id = cu.id and x.ref = b.ref)
  limit 100;
  return out;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (411402, 4, 'patch', 'auto_more:411402', $TPL$create or replace function __P__.auto_save(p jsonb) returns uuid language plpgsql security definer set search_path to '' as $f$
declare fid uuid := nullif(p->>'id','')::uuid; s jsonb; keep uuid[] := '{}'; sid uuid; i int := 0; v_only text[];
begin
  if not exists (select 1 from __P__.staff x where x.user_id = auth.uid() and x.active and x.role = 'manager') then raise exception 'Only a manager can change this.'; end if;
  if coalesce((p->>'delete')::boolean, false) then delete from __P__.auto_flows where id = fid; return fid; end if;
  if coalesce(btrim(p->>'name'), '') = '' or coalesce(btrim(p->>'tag'), '') = '' then raise exception 'Give it a name and a tag.'; end if;
  if fid is null then
    insert into __P__.auto_flows (name, tag, kind, channel, active) values (btrim(p->>'name'), lower(btrim(p->>'tag')), coalesce(p->>'kind','stay'), coalesce(p->>'channel','wa_else_email'), coalesce((p->>'active')::boolean, false)) returning id into fid;
  else
    update __P__.auto_flows set name = btrim(p->>'name'), tag = lower(btrim(p->>'tag')), kind = coalesce(p->>'kind', kind), channel = coalesce(p->>'channel', channel),
      active = coalesce((p->>'active')::boolean, active) where id = fid;
  end if;
  if p ? 'steps' then
  for s in select * from jsonb_array_elements(coalesce(p->'steps', '[]'::jsonb)) loop
    i := i + 1; sid := nullif(s->>'id','')::uuid;
    v_only := coalesce((select array_agg(x) from jsonb_array_elements_text(case when jsonb_typeof(s->'only_if') = 'array' then s->'only_if' else '[]'::jsonb end) x
      where x in ('last','no_package','no_stay','first')), '{}');
    if coalesce(s->>'trigger','booked') not in ('booked','before','after','after_start','before_end') then raise exception 'Choose when the message goes.'; end if;
    if sid is not null and exists (select 1 from __P__.auto_steps where id = sid and flow_id = fid) then
      update __P__.auto_steps set ord = i, trigger = coalesce(s->>'trigger', trigger), hours = greatest(0, least(2000, coalesce((s->>'hours')::int, 0))), only_if = v_only,
        subject = nullif(btrim(s->>'subject'), ''), body = coalesce(s->>'body', ''),
        wa_template = case when body is distinct from coalesce(s->>'body', '') or trigger is distinct from coalesce(s->>'trigger', trigger) then null else wa_template end,
        wa_params = case when body is distinct from coalesce(s->>'body', '') or trigger is distinct from coalesce(s->>'trigger', trigger) then null else wa_params end,
        active_since = case when not active and coalesce((s->>'active')::boolean, true) then now() else active_since end,
        active = coalesce((s->>'active')::boolean, true) where id = sid;
    else
      insert into __P__.auto_steps (flow_id, ord, trigger, hours, only_if, subject, body, active) values (fid, i, coalesce(s->>'trigger','booked'), greatest(0, least(2000, coalesce((s->>'hours')::int, 0))), v_only,
        nullif(btrim(s->>'subject'), ''), coalesce(s->>'body', ''), coalesce((s->>'active')::boolean, true)) returning id into sid;
    end if;
    keep := keep || sid;
  end loop;
  delete from __P__.auto_steps where flow_id = fid and not (id = any(keep));
  end if;
  return fid;
end $f$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'auto_more:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
