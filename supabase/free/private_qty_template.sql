delete from mf.template where name like 'private_qty:%';
insert into mf.template (ord, phase, kind, name, sql) values (306401, 3, 'patch', 'private_qty:306401', $TPL$alter table __P__.web_pkg_orders add column if not exists qty int not null default 1;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1005201, 10, 'patch', 'private_qty:1005201', $TPL$do $p$
declare s text; a text[]; b text[]; i int; f regprocedure;
begin
  -- the order: checks how many, multiplies the price, keeps the number on the order
  f := to_regprocedure('__P__.web_pkg_order(jsonb)');
  if f is null then raise notice 'web_pkg_order not here, skipped'; else
  s := pg_get_functiondef(f);
  if position('/* pk_qty */' in s) > 0 then raise notice 'web_pkg_order already done'; else
  a := array[
    'ad jsonb; adl text;',
    'if k.price_thb < 20 then raise exception ''That package cannot be bought online.''; end if;',
    'tot := k.price_thb + ',
    'values (k.id, k.name || coalesce(',
    'tot, k.price_thb,',
    'start_on, note, private_req)',
    'pr) returning id into oid;',
    '''what'', k.name ||'];
  b := array[
    'ad jsonb; adl text; q int := 1; /* pk_qty */',
    'if k.price_thb < 20 then raise exception ''That package cannot be bought online.''; end if;
  if coalesce(p->>''qty'', ''1'') !~ ''^\d{1,2}$'' then raise exception ''Choose how many sessions.''; end if;
  if (p->>''qty'')::int > 1 then
    if not __Q__.feature(''web_private_qty'', true) or not (''Privates'' = any (coalesce(k.covers, ''{}''))) or coalesce(k.visit_limit, 0) <> 1 then
      raise exception ''For more sessions, choose a pack.''; end if;
    q := least((p->>''qty'')::int, 10);
  end if;',
    'tot := k.price_thb * q + ',
    'values (k.id, k.name || case when q > 1 then '' x '' || q else '''' end || coalesce(',
    'tot, k.price_thb * q,',
    'start_on, note, private_req, qty)',
    'pr, q) returning id into oid;',
    '''what'', k.name || case when q > 1 then '' x '' || q else '''' end ||'];
  for i in 1..array_length(a, 1) loop
    if position(a[i] in s) = 0 then raise notice 'web_pkg_order is an older version (no %), skipped', a[i]; s := null; exit; end if;
    s := replace(s, a[i], b[i]);
  end loop;
  if s is not null then execute s; end if;
  end if; end if;

  -- paid: the package gets every session bought
  f := to_regprocedure('__Q__.web_pkg_paid(uuid,text,integer)');
  if f is null then raise notice 'web_pkg_paid not here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('/* pk_qty */' in s) > 0 then raise notice 'web_pkg_paid already done'; return; end if;
  a := array[
    'declare o ',
    'values (cid, k.id, k.name, coalesce(o.pkg_price_thb',
    'k.visit_limit, k.visit_limit, k.per_week_limit, k.duration_days,',
    'title = ''Website purchase: '' || k.name ||'];
  b := array[
    'declare /* pk_qty */ o ',
    'values (cid, k.id, k.name || case when coalesce(o.qty, 1) > 1 then '' x '' || o.qty else '''' end, coalesce(o.pkg_price_thb',
    'k.visit_limit * coalesce(o.qty, 1), k.visit_limit * coalesce(o.qty, 1), k.per_week_limit, k.duration_days,',
    'title = ''Website purchase: '' || k.name || case when coalesce(o.qty, 1) > 1 then '' x '' || o.qty else '''' end ||'];
  for i in 1..array_length(a, 1) loop
    if position(a[i] in s) = 0 then raise notice 'web_pkg_paid is an older version (no %), skipped', a[i]; return; end if;
    s := replace(s, a[i], b[i]);
  end loop;
  execute s;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'private_qty:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
