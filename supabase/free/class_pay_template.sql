delete from mf.template where name like 'class_pay:%';
insert into mf.template (ord, phase, kind, name, sql) values (307101, 3, 'patch', 'class_pay:307101', $TPL$alter table __P__.classes add column if not exists pay_share boolean not null default false;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (307102, 3, 'patch', 'class_pay:307102', $TPL$alter table __P__.classes add column if not exists pay_min_thb int;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (307103, 3, 'patch', 'class_pay:307103', $TPL$alter table __P__.classes add column if not exists pay_pct int;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (307104, 3, 'patch', 'class_pay:307104', $TPL$alter table __P__.classes add column if not exists pay_since date;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (307105, 3, 'patch', 'class_pay:307105', $TPL$alter table __P__.packages add column if not exists class_value_thb int;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (307106, 3, 'patch', 'class_pay:307106', $TPL$create table if not exists __P__.class_pay (
  id uuid primary key default gen_random_uuid(),
  class_id uuid not null, day date not null, coach_id uuid not null,
  people int not null default 0, received_thb int not null default 0, share_thb int not null default 0,
  lines jsonb not null default '[]'::jsonb,
  payout_id uuid references __P__.commission_payouts(id) on delete cascade,
  created_at timestamptz not null default now());$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006001, 10, 'patch', 'class_pay:1006001', $TPL$create index if not exists class_pay_key on __P__.class_pay (class_id, day, coach_id);$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (307107, 3, 'patch', 'class_pay:307107', $TPL$alter table __P__.class_pay enable row level security;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200121, 11, 'patch', 'class_pay:1200121', $TPL$revoke all on __P__.class_pay from anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (407301, 4, 'patch', 'class_pay:407301', $TPL$create or replace function __Q__.class_pay_since() returns trigger language plpgsql security definer set search_path = '' as $f$
begin
  if new.pay_share and (tg_op = 'INSERT' or not coalesce(old.pay_share, false)) then new.pay_since := coalesce(new.pay_since, __Q__.bkk_today()); end if;
  if tg_op = 'UPDATE' and new.pay_share and old.pay_share and old.pay_since is not null then new.pay_since := old.pay_since; end if;
  return new;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (905101, 9, 'patch', 'class_pay:905101', $TPL$drop trigger if exists class_pay_since on __P__.classes;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (905102, 9, 'patch', 'class_pay:905102', $TPL$create trigger class_pay_since before insert or update of pay_share on __P__.classes for each row execute function __Q__.class_pay_since();$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (407302, 4, 'patch', 'class_pay:407302', $TPL$create or replace function __Q__.visit_value(p_purchase uuid) returns int language sql stable security definer set search_path = '' as $f$
  select case when pu.id is null or pu.cancelled or pu.refunded_at is not null then 0
              when pk.class_value_thb is not null then pk.class_value_thb
              when coalesce(pu.visit_limit, 0) > 0 then round(greatest(0, coalesce(pu.price_thb, 0) - coalesce(pu.fee_thb, 0) - coalesce(pu.tax_thb, 0))::numeric / pu.visit_limit)::int
              else 0 end
  from (select p_purchase id) x left join __P__.purchases pu on pu.id = x.id left join __P__.packages pk on pk.id = pu.package_id
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (407303, 4, 'patch', 'class_pay:407303', $TPL$create or replace function __Q__.class_pay_unpaid(p_upto date)
returns table(class_id uuid, day date, at text, title text, coach_id uuid, coaches int, people int, received int, share int, lines jsonb)
language sql stable security definer set search_path = '' as $f$
  with ses as (
    select k.id class_id, d.day, k.title, to_char(k.start_time, 'HH24:MI') at, coalesce(k.pay_min_thb, 0) mn, coalesce(k.pay_pct, 50) pct
    from __P__.classes k
    join (select ch.class_id, ch.day from __P__.checkins ch where ch.class_id is not null
          union select sc.ref_id, sc.day from __P__.staff_clock sc where sc.kind = 'class' and sc.ref_id is not null and not sc.voided) d on d.class_id = k.id
    where k.pay_share and d.day >= coalesce(k.pay_since, __Q__.bkk_today()) and d.day <= least(p_upto, __Q__.bkk_today())),
  agg as (
    select s.*, (select count(*)::int from __P__.checkins ch where ch.class_id = s.class_id and ch.day = s.day) people,
      (select coalesce(sum(__Q__.visit_value(ch.purchase_id)), 0)::int from __P__.checkins ch where ch.class_id = s.class_id and ch.day = s.day) received,
      (select coalesce(jsonb_agg(jsonb_build_object('who', coalesce(cu.name, 'Guest'), 'pack', coalesce(pu.package_name, 'No pack'), 'value', __Q__.visit_value(ch.purchase_id)) order by cu.name), '[]'::jsonb)
         from __P__.checkins ch left join __P__.customers cu on cu.id = ch.customer_id left join __P__.purchases pu on pu.id = ch.purchase_id
         where ch.class_id = s.class_id and ch.day = s.day) lines,
      array(select distinct sc.staff_id from __P__.staff_clock sc where sc.kind = 'class' and sc.ref_id = s.class_id and sc.day = s.day and not sc.voided) cids
    from ses s)
  select a.class_id, a.day, a.at, a.title, c.cid, greatest(1, cardinality(a.cids)), a.people, a.received,
    case when a.people = 0 then 0 else round(greatest(a.mn, round(a.received * a.pct / 100.0)) / greatest(1, cardinality(a.cids))::numeric)::int end, a.lines
  from agg a left join lateral unnest(case when cardinality(a.cids) = 0 then array[null::uuid] else a.cids end) c(cid) on true
  where a.people > 0
    and not exists (select 1 from __P__.class_pay cp where cp.class_id = a.class_id and cp.day = a.day and cp.coach_id = c.cid)
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (407304, 4, 'patch', 'class_pay:407304', $TPL$create or replace function __P__.class_pay_open() returns jsonb language plpgsql stable security definer set search_path = '' as $f$
begin
  if coalesce(__Q__.staff_role(), '') <> 'manager' and not (__Q__.real_role() = 'admin' and __Q__.can('staff')) then return '[]'::jsonb; end if;
  if not __Q__.feature('class_pay', false) then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('class_id', x.class_id, 'day', x.day, 'at', x.at, 'title', x.title, 'coach_id', x.coach_id, 'coaches', x.coaches,
    'people', x.people, 'received', x.received, 'share', x.share, 'lines', x.lines) order by x.day, x.at) from __Q__.class_pay_unpaid(__Q__.bkk_today()) x), '[]'::jsonb);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200122, 11, 'patch', 'class_pay:1200122', $TPL$revoke all on function __P__.class_pay_open(), __Q__.class_pay_unpaid(date), __Q__.visit_value(uuid) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200123, 11, 'patch', 'class_pay:1200123', $TPL$grant execute on function __P__.class_pay_open() to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006002, 10, 'patch', 'class_pay:1006002', $TPL$do $p$
declare d text; n text;
begin
  -- paying commission also pays the commission classes (same payment, a line per class)
  if to_regprocedure('__P__.commission_pay(uuid,date,date,text)') is not null then
    d := pg_get_functiondef('__P__.commission_pay(uuid,date,date,text)'::regprocedure);
    if position('class_pay_unpaid' in d) = 0 then
      n := replace(d, '  if jsonb_array_length(out) = 0 then raise exception ''Nothing to pay: no finished privates waiting up to that date.''; end if;',
'  /* class_pay: commission classes */
  if __Q__.feature(''class_pay'', false) then
  for c in
    select x.coach_id, count(*)::int n, sum(x.received)::int got, sum(x.share)::int share,
      jsonb_agg(jsonb_build_object(''kind'', ''class'', ''class_id'', x.class_id, ''date'', x.day, ''time'', x.at, ''customer'', x.title || '', '' || x.people || case when x.people = 1 then '' person'' else '' people'' end || case when x.coaches > 1 then '', shared by '' || x.coaches || '' coaches'' else '''' end,
        ''price'', x.received, ''share'', x.share, ''pay'', ''Class'') order by x.day, x.at) lines
    from __Q__.class_pay_unpaid(p_upto) x where x.coach_id is not null and (p_coach is null or x.coach_id = p_coach)
    group by x.coach_id
  loop
    v_id := null;
    select (o->>''id'')::uuid into v_id from jsonb_array_elements(out) o where (o->>''coach_id'')::uuid = c.coach_id limit 1;
    if v_id is null then
      insert into __P__.commission_payouts (coach_id, paid_on, upto, n, received_thb, share_thb, lines, note, created_by)
        values (c.coach_id, p_paid_on, p_upto, c.n, c.got, c.share, c.lines, nullif(btrim(left(p_note,300)),''''), v_who) returning id into v_id;
      out := out || jsonb_build_object(''id'', v_id, ''coach_id'', c.coach_id, ''n'', c.n, ''share'', c.share);
    else
      update __P__.commission_payouts set n = n + c.n, received_thb = received_thb + c.got, share_thb = share_thb + c.share, lines = lines || c.lines where id = v_id;
    end if;
    insert into __P__.class_pay (class_id, day, coach_id, people, received_thb, share_thb, lines, payout_id)
      select x.class_id, x.day, x.coach_id, x.people, x.received, x.share, x.lines, v_id from __Q__.class_pay_unpaid(p_upto) x where x.coach_id = c.coach_id;
  end loop;
  end if;
  if jsonb_array_length(out) = 0 then raise exception ''Nothing to pay: no finished privates or commission classes waiting up to that date.''; end if;');
      if n = d then raise notice 'commission_pay is a different version, skipped'; else execute n; end if;
    end if;
  end if;
  -- undoing a payment puts its classes back too
  if to_regprocedure('__P__.commission_undo(uuid)') is not null then
    d := pg_get_functiondef('__P__.commission_undo(uuid)'::regprocedure);
    if position('class_pay' in d) = 0 then
      n := replace(d, '  update __P__.privates set payout_id = null where payout_id = p_id;', '  update __P__.privates set payout_id = null where payout_id = p_id;
  delete from __P__.class_pay where payout_id = p_id;');
      if n = d then raise notice 'commission_undo is a different version, skipped'; else execute n; end if;
    end if;
  end if;
  -- any coach can check in for a commission class (Clock)
  if to_regprocedure('__P__.staff_clock_punch(text,text,uuid,text)') is not null then
    d := pg_get_functiondef('__P__.staff_clock_punch(text,text,uuid,text)'::regprocedure);
    if position('pay_share' in d) = 0 then
      n := replace(d, 'select * into k from __P__.classes where id = p_ref and me = any(coach_ids) and day = extract(isodow from t)::int - 1;',
        'select * into k from __P__.classes where id = p_ref and (me = any(coach_ids) or (pay_share and __Q__.feature(''class_pay'', false))) and day = extract(isodow from t)::int - 1;');
      if n = d then raise notice 'staff_clock_punch is a different version, skipped'; else execute n; end if;
    end if;
  end if;
  -- and sees it in Clock, My group classes today
  if to_regprocedure('__P__.staff_clock_today()') is not null then
    d := pg_get_functiondef('__P__.staff_clock_today()'::regprocedure);
    if position('pay_share' in d) = 0 then
      n := replace(d, 'from __P__.classes k where __Q__.sessions_on() and me = any(k.coach_ids) and not __Q__.on_holiday(me, t)',
        'from __P__.classes k where ((__Q__.sessions_on() and me = any(k.coach_ids)) or (k.pay_share and __Q__.feature(''class_pay'', false) and r in (''coach'',''manager'',''admin''))) and not __Q__.on_holiday(me, t)');
      if n = d then raise notice 'staff_clock_today is a different version, skipped'; else execute n; end if;
    end if;
  end if;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'class_pay:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
