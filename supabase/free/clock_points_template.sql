insert into mf.template (ord, phase, kind, name, sql) values (309602, 3, 'patch', 'clock_points:309602', $TPL$create table if not exists __P__.clock_points (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  code text not null unique default encode(extensions.gen_random_bytes(12), 'hex'),
  active boolean not null default true,
  work_start time, work_end time, break_start time, break_end time,
  sort int not null default 100,
  created_at timestamptz not null default now());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309603, 3, 'patch', 'clock_points:309603', $TPL$alter table __P__.clock_points enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309604, 3, 'patch', 'clock_points:309604', $TPL$alter table __P__.staff add column if not exists clock_point_id uuid references __P__.clock_points(id) on delete set null;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309605, 3, 'patch', 'clock_points:309605', $TPL$alter table __P__.staff_clock add column if not exists point text;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201602, 11, 'patch', 'clock_points:1201602', $TPL$grant select (clock_point_id) on __P__.staff to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409602, 4, 'patch', 'clock_points:409602', $TPL$create or replace function __Q__.clock_point_for(p_code text, p_staff uuid) returns text
language plpgsql stable security definer set search_path = '' as $f$
declare pt __P__.clock_points; mine __P__.clock_points;
begin
  if p_code is null or p_code = '' then raise exception 'Scan the staff QR code in the office first.'; end if;
  select c.* into mine from __P__.staff s join __P__.clock_points c on c.id = s.clock_point_id and c.active where s.id = p_staff;
  select * into pt from __P__.clock_points where code = p_code and active;
  if pt.id is not null then
    if mine.id is not null and mine.id <> pt.id then raise exception 'Scan the staff QR code of your own department: %.', mine.name; end if;
    return pt.name;
  end if;
  if p_code = (select value from __Q__.sync_settings where key = 'staff_clock_code') then
    if mine.id is not null then raise exception 'Scan the staff QR code of your own department: %.', mine.name; end if;
    return 'Office';
  end if;
  raise exception 'Scan the staff QR code in the office first.';
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409603, 4, 'patch', 'clock_points:409603', $TPL$create or replace function __P__.clock_points_list() returns jsonb
language plpgsql stable security definer set search_path = '' as $f$
begin
  if not coalesce(__Q__.staff_role() = 'manager', false) then raise exception 'Only a manager can see this.'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'code', code, 'active', active,
    'work_start', to_char(work_start, 'HH24:MI'), 'work_end', to_char(work_end, 'HH24:MI'),
    'break_start', to_char(break_start, 'HH24:MI'), 'break_end', to_char(break_end, 'HH24:MI'),
    'staff', (select count(*) from __P__.staff s where s.clock_point_id = c.id and s.active)) order by sort, name), '[]'::jsonb) from __P__.clock_points c);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (409604, 4, 'patch', 'clock_points:409604', $TPL$create or replace function __P__.clock_point_save(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $f$
declare r __P__.clock_points; nm text := btrim(coalesce(p->>'name', ''));
begin
  if not coalesce(__Q__.staff_role() = 'manager', false) then raise exception 'Only a manager can change this.'; end if;
  if char_length(nm) < 2 then raise exception 'Give the department a name.'; end if;
  if nullif(p->>'id', '') is null then
    insert into __P__.clock_points (name) values (left(nm, 60)) returning * into r;
  else
    select * into r from __P__.clock_points where id = (p->>'id')::uuid;
    if r.id is null then raise exception 'That department QR is gone.'; end if;
  end if;
  update __P__.clock_points set name = left(nm, 60), active = coalesce((p->>'active')::boolean, true),
    work_start = nullif(p->>'work_start', '')::time, work_end = nullif(p->>'work_end', '')::time,
    break_start = nullif(p->>'break_start', '')::time, break_end = nullif(p->>'break_end', '')::time,
    code = case when coalesce((p->>'new_code')::boolean, false) then encode(extensions.gen_random_bytes(12), 'hex') else code end
  where id = r.id returning * into r;
  return jsonb_build_object('id', r.id, 'code', r.code);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201603, 11, 'patch', 'clock_points:1201603', $TPL$revoke all on function __P__.clock_points_list() from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201604, 11, 'patch', 'clock_points:1201604', $TPL$revoke all on function __P__.clock_point_save(jsonb) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201605, 11, 'patch', 'clock_points:1201605', $TPL$grant execute on function __P__.clock_points_list() to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1201606, 11, 'patch', 'clock_points:1201606', $TPL$grant execute on function __P__.clock_point_save(jsonb) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1008502, 10, 'patch', 'clock_points:1008502', $TPL$do $p$
declare f text; g text; r regprocedure; ok boolean;
begin
  foreach r in array array['__P__.staff_clock_punch(text,text,uuid,text)'::regprocedure, '__P__.staff_session_punch(text,text,text)'::regprocedure] loop
    f := pg_get_functiondef(r);
    if position('clock_point_for' in f) > 0 then continue; end if;
    g := replace(f, 'declare me uuid := __Q__.my_staff_id();', 'declare pt text; me uuid := __Q__.my_staff_id();');
    ok := g <> f; f := g;
    g := replace(f, E'if p_code is null or p_code <> (select value from __Q__.sync_settings where key = ''staff_clock_code'') then\n    raise exception ''Scan the staff QR code in the office first.''; end if;',
      'pt := __Q__.clock_point_for(p_code, me);');
    ok := ok and g <> f; f := g;
    g := replace(replace(f, 'insert into __P__.staff_clock (staff_id, kind, ref_id, day, in_at, in_device) values (me, p_kind, p_ref, t, now(), left(p_device, 64))',
        'insert into __P__.staff_clock (staff_id, kind, ref_id, day, in_at, in_device, point) values (me, p_kind, p_ref, t, now(), left(p_device, 64), pt)'),
      'insert into __P__.staff_clock (staff_id, kind, ref_id, slot, day, in_at, in_device) values (me, ''class'', null, p_slot, t, now(), left(p_device, 64))',
      'insert into __P__.staff_clock (staff_id, kind, ref_id, slot, day, in_at, in_device, point) values (me, ''class'', null, p_slot, t, now(), left(p_device, 64), pt)');
    ok := ok and g <> f; f := g;
    if not ok then raise notice '% is an older version, department QR codes skipped', r; continue; end if;
    execute f;
    if position('clock_point_for' in pg_get_functiondef(r)) = 0 then raise exception '% department QR patch did not apply', r; end if;
  end loop;
end $p$;$TPL$);
