insert into mf.template (ord, phase, kind, name, sql) values (308001, 3, 'patch', 'till_pictures:308001', $TPL$alter table __P__.shop_products add column if not exists menu_no text;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006901, 10, 'patch', 'till_pictures:1006901', $TPL$do $p$
declare s text; f regprocedure := to_regprocedure('__P__.shop_product_save(jsonb)');
begin
  if f is null then raise notice 'no shop_product_save here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('menu_no' in s) > 0 then return; end if;
  if position('  return pid;' in s) = 0 then raise notice 'shop_product_save is a different version, skipped'; return; end if;
  execute replace(s, '  return pid;', '  if p ? ''menu_no'' then update __P__.shop_products set menu_no = nullif(left(btrim(coalesce(p->>''menu_no'','''')), 8), '''') where id = pid; end if;
  return pid;');
  if position('menu_no' in pg_get_functiondef(f)) = 0 then raise exception 'shop_product_save patch did not apply'; end if;
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006902, 10, 'patch', 'till_pictures:1006902', $TPL$do $p$
declare s text; f regprocedure := to_regprocedure('__P__.shop_catalog()');
begin
  if f is null then raise notice 'no shop_catalog here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('menu_no' in s) > 0 then return; end if;
  if position('''sku'', p.sku,' in s) = 0 then raise notice 'shop_catalog is a different version, skipped'; return; end if;
  execute replace(s, '''sku'', p.sku,', '''sku'', p.sku, ''menu_no'', p.menu_no,');
  if position('menu_no' in pg_get_functiondef(f)) = 0 then raise exception 'shop_catalog patch did not apply'; end if;
end $p$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (408201, 4, 'patch', 'till_pictures:408201', $TPL$create or replace function __P__.shop_menu_numbers(p jsonb) returns int language plpgsql security definer set search_path to '' as $f$
declare n int := 0; x jsonb;
begin
  if coalesce(__Q__.staff_role(),'') <> 'manager' then raise exception 'Only a manager can change products.'; end if;
  if jsonb_typeof(p) <> 'array' then return 0; end if;
  for x in select * from jsonb_array_elements(p) loop
    update __P__.shop_products set menu_no = nullif(left(btrim(coalesce(x->>'menu_no','')), 8), '') where id = (x->>'id')::uuid
      and menu_no is distinct from nullif(left(btrim(coalesce(x->>'menu_no','')), 8), '');
    if found then n := n + 1; end if;
  end loop;
  return n;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200401, 11, 'patch', 'till_pictures:1200401', $TPL$revoke all on function __P__.shop_menu_numbers(jsonb) from public, anon;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200402, 11, 'patch', 'till_pictures:1200402', $TPL$grant execute on function __P__.shop_menu_numbers(jsonb) to authenticated;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'till_pictures:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
