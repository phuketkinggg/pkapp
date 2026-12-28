insert into mf.template (ord, phase, kind, name, sql) values (411501, 4, 'patch', 'auto_once:411501', $TPL$create or replace function __P__.auto_due() returns jsonb language plpgsql security definer set search_path to '' as $f$
declare out jsonb;
begin
  perform __Q__.auto_tag_run();
  with bk as (select * from __Q__.auto_bookings())
  select coalesce(jsonb_agg(z.j), '[]'::jsonb) into out from (select distinct on (st.id, cu.id) jsonb_build_object('step_id', st.id, 'flow', f.name, 'channel', f.channel, 'customer_id', cu.id, 'ref', b.ref, 'trigger', st.trigger,
      'name', split_part(btrim(coalesce(cu.name, '')), ' ', 1), 'full_name', cu.name, 'email', cu.email,
      'phone', coalesce((select ch.social_id from __P__.chats ch where ch.kind = 'wa' and ch.customer_id = cu.id order by ch.last_at desc nulls last limit 1), __Q__.wa_number(cu.phone, (select __Q__.wa_remind_cfg()->>'cc'))),
      'subject', st.subject, 'body', st.body, 'wa_template', st.wa_template, 'wa_params', to_jsonb(st.wa_params),
      'date', to_char(b.start_at at time zone 'Asia/Bangkok', 'FMDay DD FMMonth'), 'time', to_char(b.start_at at time zone 'Asia/Bangkok', 'HH24:MI'), 'what', b.what) j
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
    -- one message per customer per step a day, however many bookings they have
    and not exists (select 1 from bk b3 where b3.kind = b.kind and b3.customer_id = b.customer_id and b3.start_at = b.start_at and b3.ref < b.ref)
    and not exists (select 1 from __Q__.auto_sent x where x.step_id = st.id and x.customer_id = cu.id and x.sent_at > now() - interval '20 hours')
  order by st.id, cu.id, b.start_at
  limit 100) z;
  return out;
end $f$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'auto_once:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
