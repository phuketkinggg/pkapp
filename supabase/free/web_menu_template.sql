insert into mf.template (ord, phase, kind, name, sql) values (408301, 4, 'patch', 'web_menu:408301', $TPL$create or replace function __P__.menu_public() returns jsonb language plpgsql stable security definer set search_path to '' as $f$
declare s jsonb; k jsonb; b jsonb;
begin
  if not __Q__.feature('web_menu', false) then return jsonb_build_object('off', true); end if;
  s := (select case when a.value ~ '^\s*\{' then a.value::jsonb end from __P__.app_settings a where a.key = 'web_menu');
  k := __Q__.kitchen_now();
  b := __Q__.counter_now('bar');
  return jsonb_build_object(
    'title', coalesce(nullif(btrim(s->>'title'), ''), __Q__.biz_main()),
    'intro', nullif(btrim(coalesce(s->>'intro', '')), ''),
    'where', coalesce(nullif(btrim(s->>'where'), ''), 'Table number'),
    'accent', coalesce((select case when a.value ~ '^\s*\{' then a.value::jsonb->>'accent' end from __P__.app_settings a where a.key = 'app_theme'), '#B88A44'),
    'order', __Q__.feature('web_menu_order', false),
    'kitchen', k, 'bar', b,
    'sections', coalesce((select jsonb_agg(jsonb_build_object('name', x.cat, 'items', x.items) order by x.first, x.cat) from (
      select coalesce(c.name, 'Menu') cat,
        min(case when p.menu_no ~ '^\d{1,6}$' then p.menu_no::int end) first,
        jsonb_agg(jsonb_build_object('id', p.id, 'no', p.menu_no, 'name', p.name, 'description', nullif(btrim(coalesce(p.description, '')), ''),
          'price', p.price_thb, 'image', p.image_url, 'kitchen', p.kitchen, 'sold_out', p.sold_out_on = __Q__.bkk_today(),
          'mods', (select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'required', m.required, 'multi', m.multi, 'options', m.options) order by m.sort, m.name)
                   from __P__.shop_modifiers m where m.active and m.id = any (coalesce(p.modifier_ids, '{}')) and __Q__.feature('shop_modifiers', true)))
          order by case when p.menu_no ~ '^\d{1,6}$' then p.menu_no::int end nulls last, p.menu_no, p.name) items
      from __P__.shop_products p left join __P__.shop_categories c on c.id = p.category_id
      where p.active and p.in_app and not p.open_price and coalesce(p.price_thb, 0) > 0 and nullif(btrim(coalesce(p.menu_no, '')), '') is not null
      group by c.name) x), '[]'::jsonb));
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408302, 4, 'patch', 'web_menu:408302', $TPL$create or replace function __P__.menu_order(p jsonb) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare v_name text := left(btrim(coalesce(p->>'name', '')), 60); v_where text := left(btrim(coalesce(p->>'where', '')), 60);
  v_phone text := nullif(left(btrim(coalesce(p->>'phone', '')), 30), ''); v_note text := nullif(left(btrim(coalesce(p->>'note', '')), 200), '');
  o __P__.shop_orders%rowtype; it jsonb; pr __P__.shop_products%rowtype; qty int; sub int := 0; anyk boolean := false; anyb boolean := false;
  md jsonb; descr text; loc uuid := __Q__.shop_app_location();
begin
  if not __Q__.feature('web_menu', false) or not __Q__.feature('web_menu_order', false) then raise exception 'Ordering here is off. Please order at the counter.'; end if;
  if v_name = '' then raise exception 'Type your name.'; end if;
  if v_where = '' then raise exception 'Tell us where you are sitting.'; end if;
  if jsonb_typeof(p->'items') <> 'array' or jsonb_array_length(p->'items') = 0 then raise exception 'Add something first.'; end if;
  if jsonb_array_length(p->'items') > 30 then raise exception 'That order is too big. Please order at the counter.'; end if;
  if (select count(*) from __P__.shop_orders where web and web_card = false and note like 'Menu order%' and created_at > now() - interval '10 minutes') > 25 then
    raise exception 'Lots of orders right now. Please order at the counter.'; end if;
  insert into __P__.shop_orders (source, web, status, note, deliver_to, location_id)
    values ('app', true, 'void', left('Menu order from ' || v_name || coalesce(', ' || v_phone, '') || coalesce('. ' || v_note, ''), 300), v_where, loc) returning * into o;
  for it in select * from jsonb_array_elements(p->'items') loop
    if coalesce(it->>'product_id', '') !~ '^[0-9a-f-]{36}$' then raise exception 'Something in your order is not on the menu. Refresh the page.'; end if;
    select * into pr from __P__.shop_products where id = (it->>'product_id')::uuid and active and in_app and not open_price and nullif(btrim(coalesce(menu_no, '')), '') is not null;
    if pr.id is null then raise exception 'Something in your order is no longer on the menu. Refresh the page.'; end if;
    if pr.sold_out_on = __Q__.bkk_today() then raise exception '% is sold out today.', pr.name; end if;
    qty := least(greatest(coalesce((it->>'qty')::int, 1), 1), 20);
    md := __Q__.shop_mods(pr.id, it->'mods'); pr.price_thb := pr.price_thb + coalesce((md->>'extra')::int, 0);
    insert into __P__.shop_order_items (order_id, product_id, name, price_thb, qty, note, kitchen, mods)
      values (o.id, pr.id, left(pr.name || coalesce(' (' || nullif(md->>'label', '') || ')', ''), 200), pr.price_thb, qty, left(nullif(btrim(it->>'note'), ''), 120), pr.kitchen, md->'list');
    sub := sub + pr.price_thb * qty; anyk := anyk or pr.kitchen; anyb := anyb or not pr.kitchen;
  end loop;
  if anyk and not coalesce((__Q__.kitchen_now()->>'open')::boolean, true) then raise exception '%', __Q__.kitchen_now()->>'text'; end if;
  if anyb and not coalesce((__Q__.counter_now('bar')->>'open')::boolean, true) then raise exception '%', __Q__.counter_now('bar')->>'text'; end if;
  update __P__.shop_orders set subtotal_thb = sub, total_thb = sub, status = 'waiting', kitchen_status = case when anyk then 'new' end,
    shift_id = (select id from __P__.shop_shifts where closed_at is null and location_id = loc)
  where id = o.id returning * into o;
  perform __Q__.shop_order_stock(o.id, -1, 'sale');
  select string_agg(i.qty || ' x ' || i.name, ', ') into descr from __P__.shop_order_items i where i.order_id = o.id;
  insert into __P__.notices (kind, ref_id, title, detail)
    values ('shop', o.id, 'Menu order #' || o.number || ', ' || v_name || ', ' || v_where,
      left(coalesce(descr, ''), 220) || '. ' || to_char(sub, 'FM999,999,990') || ' THB, pays at the counter.');
  return jsonb_build_object('id', o.id, 'number', o.number, 'total', sub);
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408303, 4, 'patch', 'web_menu:408303', $TPL$create or replace function __P__.menu_order_status(p_id uuid) returns jsonb language sql stable security definer set search_path to '' as $f$
  select jsonb_build_object('number', o.number, 'total', o.total_thb, 'paid', o.status in ('paid', 'room'), 'void', o.status in ('void', 'refunded'),
    'kitchen', o.kitchen_status,
    'items', (select coalesce(jsonb_agg(jsonb_build_object('name', i.name, 'qty', i.qty) order by i.name), '[]'::jsonb) from __P__.shop_order_items i where i.order_id = o.id and not coalesce(i.removed, false)))
  from __P__.shop_orders o where o.id = p_id and o.web and o.note like 'Menu order%' and o.created_at > now() - interval '24 hours'
$f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200501, 11, 'patch', 'web_menu:1200501', $TPL$revoke all on function __P__.menu_public() from public;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200502, 11, 'patch', 'web_menu:1200502', $TPL$revoke all on function __P__.menu_order(jsonb) from public;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200503, 11, 'patch', 'web_menu:1200503', $TPL$revoke all on function __P__.menu_order_status(uuid) from public;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200504, 11, 'patch', 'web_menu:1200504', $TPL$grant execute on function __P__.menu_public() to anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200505, 11, 'patch', 'web_menu:1200505', $TPL$grant execute on function __P__.menu_order(jsonb) to anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200506, 11, 'patch', 'web_menu:1200506', $TPL$grant execute on function __P__.menu_order_status(uuid) to anon, authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'web_menu:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
