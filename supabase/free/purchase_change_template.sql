delete from mf.template where name like 'purchase_change:%';
insert into mf.template (ord, phase, kind, name, sql) values (406701, 4, 'patch', 'purchase_change:406701', $TPL$create or replace function __P__.purchase_change_options(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $f$
declare k __P__.purchases; paid int;
begin
  if not __Q__.is_desk() then raise exception 'Not allowed.'; end if;
  select * into k from __P__.purchases where id = p_id;
  if k.id is null then raise exception 'That package is not there any more.'; end if;
  if k.refunded_at is not null or coalesce(k.cancelled, false) then raise exception 'That package was refunded or cancelled.'; end if;
  paid := greatest(__Q__.refundable(p_id, null), 0);
  return jsonb_build_object('name', k.package_name, 'price', k.price_thb, 'paid', paid,
    'online', exists (select 1 from __P__.payments y where y.purchase_id = k.id and y.stripe_session like 'cs_%' and not coalesce(y.voided, false) and y.amount_thb > 0),
    'options', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'price', x.price_thb,
        'back', greatest(least(paid, coalesce(k.price_thb, 0)) - x.price_thb, 0), 'owe', greatest(x.price_thb - paid, 0)) order by x.name)
      from __P__.packages x where x.active and x.price_thb is not null and x.id is distinct from k.package_id
        and not coalesce(x.covers, '{}') <@ array['Meals']::text[]), '[]'::jsonb));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200061, 11, 'patch', 'purchase_change:1200061', $TPL$revoke all on function __P__.purchase_change_options(uuid) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200062, 11, 'patch', 'purchase_change:1200062', $TPL$grant execute on function __P__.purchase_change_options(uuid) to authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (406702, 4, 'patch', 'purchase_change:406702', $TPL$create or replace function __P__.purchase_change(p_id uuid, p_package uuid, p_pin text, p_reason text, p_method text default 'cash', p_dry boolean default false, p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $f$
declare k __P__.purchases; x __P__.packages; who uuid; why text := btrim(coalesce(p_reason, '')); paid int; back int; used int; cn text;
begin
  if not __Q__.is_desk() then raise exception 'Not allowed.'; end if;
  if not __Q__.feature('purchase_change', true) then raise exception 'Switched off in Settings, Features.'; end if;
  who := __Q__.manager_pin(p_pin);
  if why = '' then raise exception 'Say why it is changed.'; end if;
  select * into k from __P__.purchases where id = p_id for update;
  if k.id is null then raise exception 'That package is not there any more.'; end if;
  if k.refunded_at is not null or coalesce(k.cancelled, false) then raise exception 'That package was refunded or cancelled.'; end if;
  select * into x from __P__.packages where id = p_package and active;
  if x.id is null or x.price_thb is null then raise exception 'Choose the package to change to.'; end if;
  paid := greatest(__Q__.refundable(p_id, null), 0);
  back := greatest(least(paid, coalesce(k.price_thb, 0)) - x.price_thb, 0);
  if p_dry then
    return jsonb_build_object('back', back, 'owe', greatest(x.price_thb - paid, 0), 'new', x.name,
      'session', (select split_part(y.stripe_session, ':', 1) from __P__.payments y where y.purchase_id = k.id and y.stripe_session like 'cs_%' and not coalesce(y.voided, false) and y.amount_thb > 0 order by y.day limit 1));
  end if;
  used := case when k.visit_limit is not null then greatest(k.visit_limit - coalesce(k.visits_left, k.visit_limit), 0) end;
  update __P__.purchases set package_id = x.id, package_name = x.name, price_thb = x.price_thb, covers = coalesce(x.covers, '{}'), times = x.times,
    visit_limit = x.visit_limit, visits_left = case when x.visit_limit is not null then greatest(x.visit_limit - coalesce(used, 0), 0) end,
    per_week_limit = x.per_week_limit, duration_days = x.duration_days,
    expires_on = case when k.starts_on is not null and x.duration_days is not null then k.starts_on + x.duration_days - 1 else k.expires_on end
  where id = k.id;
  if back > 0 then
    perform __Q__.pay_insert(k.customer_id, k.id, null, null, -back, coalesce(nullif(p_method, ''), 'cash'), __Q__.bkk_today(),
      'Changed from ' || k.package_name || ' to ' || x.name || ': ' || why || coalesce('. ' || nullif(p_note, ''), ''));
  end if;
  select name into cn from __P__.customers where id = k.customer_id;
  insert into __P__.notices (kind, customer_id, ref_id, title, detail)
    values ('refund', k.customer_id, k.id, 'Package changed: ' || coalesce(cn, 'a customer'),
      k.package_name || ' changed to ' || x.name || '. ' || case when back > 0 then to_char(back, 'FM999,999,990') || ' THB back' || case when p_method = 'stripe' then ' to their card' else '' end || '. ' else '' end || why);
  return jsonb_build_object('ok', true, 'back', back, 'new', x.name, 'owe', greatest(x.price_thb - paid, 0), 'by', who);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200063, 11, 'patch', 'purchase_change:1200063', $TPL$revoke all on function __P__.purchase_change(uuid, uuid, text, text, text, boolean, text) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200064, 11, 'patch', 'purchase_change:1200064', $TPL$grant execute on function __P__.purchase_change(uuid, uuid, text, text, text, boolean, text) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'purchase_change:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
