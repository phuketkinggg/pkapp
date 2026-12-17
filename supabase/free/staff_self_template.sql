insert into mf.template (ord, phase, kind, name, sql) values (309702, 3, 'patch', 'staff_self:309702', $TPL$alter table __P__.staff drop constraint if exists staff_role_check;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309703, 3, 'patch', 'staff_self:309703', $TPL$alter table __P__.staff add constraint staff_role_check check (role = any (array['manager','admin','front_desk','coach','resort','housekeeping','kitchen','investor','maintenance','staff']));$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409702, 4, 'patch', 'staff_self:409702', $TPL$create or replace function __P__.staff_my_work(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $f$
declare me uuid := __Q__.my_staff_id(); s __P__.staff;
begin
  if me is null then raise exception 'This login is not a staff member.'; end if;
  if p_to < p_from or p_to - p_from > 62 then raise exception 'Pick up to two months.'; end if;
  select * into s from __P__.staff where id = me;
  return jsonb_build_object('today', __Q__.bkk_today(),
    'work_days', to_jsonb(s.work_days), 'work_start', to_char(s.work_start, 'HH24:MI'), 'work_end', to_char(s.work_end, 'HH24:MI'),
    'break_start', to_char(s.break_start, 'HH24:MI'), 'break_end', to_char(s.break_end, 'HH24:MI'),
    'point', (select c.name from __P__.clock_points c where c.id = s.clock_point_id and c.active),
    'entries', (select coalesce(jsonb_agg(jsonb_build_object('day', c.day, 'kind', c.kind, 'in_at', c.in_at, 'out_at', c.out_at, 'point', c.point,
        'minutes', case when c.out_at is null then null else round(extract(epoch from (c.out_at - c.in_at)) / 60) end) order by c.in_at desc), '[]'::jsonb)
      from __P__.staff_clock c where c.staff_id = me and not c.voided and c.day between p_from and p_to),
    'holidays', (select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'from', h.from_date, 'to', h.to_date, 'status', h.status, 'note', h.note) order by h.from_date), '[]'::jsonb)
      from __P__.holidays h where h.staff_id = me and h.to_date >= __Q__.bkk_today() - 30));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409703, 4, 'patch', 'staff_self:409703', $TPL$create or replace function __P__.staff_holiday_request(p_from date, p_to date, p_note text) returns jsonb
language plpgsql security definer set search_path = '' as $f$
declare me uuid := __Q__.my_staff_id(); r __P__.holidays;
begin
  if me is null then raise exception 'This login is not a staff member.'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'The last day is before the first day.'; end if;
  if p_from < __Q__.bkk_today() then raise exception 'Pick days from today on.'; end if;
  if p_to - p_from > 90 then raise exception 'Ask for up to 90 days at a time.'; end if;
  if exists (select 1 from __P__.holidays where staff_id = me and status <> 'rejected' and from_date <= p_to and to_date >= p_from) then
    raise exception 'You already asked for some of those days.'; end if;
  insert into __P__.holidays (staff_id, from_date, to_date, status, note) values (me, p_from, p_to, 'requested', nullif(left(btrim(coalesce(p_note, '')), 300), ''))
  returning * into r;
  return jsonb_build_object('id', r.id);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409704, 4, 'patch', 'staff_self:409704', $TPL$create or replace function __P__.staff_holiday_cancel(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $f$
declare me uuid := __Q__.my_staff_id();
begin
  if me is null then raise exception 'This login is not a staff member.'; end if;
  delete from __P__.holidays where id = p_id and staff_id = me and status = 'requested';
  if not found then raise exception 'Only a request still waiting for a manager can be taken back.'; end if;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201702, 11, 'patch', 'staff_self:1201702', $TPL$revoke all on function __P__.staff_my_work(date, date) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201703, 11, 'patch', 'staff_self:1201703', $TPL$revoke all on function __P__.staff_holiday_request(date, date, text) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201704, 11, 'patch', 'staff_self:1201704', $TPL$revoke all on function __P__.staff_holiday_cancel(uuid) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201705, 11, 'patch', 'staff_self:1201705', $TPL$grant execute on function __P__.staff_my_work(date, date) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201706, 11, 'patch', 'staff_self:1201706', $TPL$grant execute on function __P__.staff_holiday_request(date, date, text) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201707, 11, 'patch', 'staff_self:1201707', $TPL$grant execute on function __P__.staff_holiday_cancel(uuid) to authenticated;$TPL$);
