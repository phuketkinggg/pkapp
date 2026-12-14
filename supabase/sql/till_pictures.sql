-- Pictures and menu numbers on the till (feature till_pictures): each product can have a short menu number, for example 3,
-- that matches the printed menu. The till shows the product photo behind the name with the number on top, and typing the number
-- in the till search finds it.
alter table public.shop_products add column if not exists menu_no text;

-- saving a product saves its menu number (only when the form sends one, so older apps leave it alone)
do $p$
declare s text; f regprocedure := to_regprocedure('public.shop_product_save(jsonb)');
begin
  if f is null then raise notice 'no shop_product_save here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('menu_no' in s) > 0 then return; end if;
  if position('  return pid;' in s) = 0 then raise notice 'shop_product_save is a different version, skipped'; return; end if;
  execute replace(s, '  return pid;', '  if p ? ''menu_no'' then update public.shop_products set menu_no = nullif(left(btrim(coalesce(p->>''menu_no'','''')), 8), '''') where id = pid; end if;
  return pid;');
  if position('menu_no' in pg_get_functiondef(f)) = 0 then raise exception 'shop_product_save patch did not apply'; end if;
end $p$;

-- the till gets the menu number with each product
do $p$
declare s text; f regprocedure := to_regprocedure('public.shop_catalog()');
begin
  if f is null then raise notice 'no shop_catalog here, skipped'; return; end if;
  s := pg_get_functiondef(f);
  if position('menu_no' in s) > 0 then return; end if;
  if position('''sku'', p.sku,' in s) = 0 then raise notice 'shop_catalog is a different version, skipped'; return; end if;
  execute replace(s, '''sku'', p.sku,', '''sku'', p.sku, ''menu_no'', p.menu_no,');
  if position('menu_no' in pg_get_functiondef(f)) = 0 then raise exception 'shop_catalog patch did not apply'; end if;
end $p$;

-- number many products in one go (Products, Menu numbers): [{id, menu_no}]
create or replace function public.shop_menu_numbers(p jsonb) returns int language plpgsql security definer set search_path to '' as $f$
declare n int := 0; x jsonb;
begin
  if coalesce(private.staff_role(),'') <> 'manager' then raise exception 'Only a manager can change products.'; end if;
  if jsonb_typeof(p) <> 'array' then return 0; end if;
  for x in select * from jsonb_array_elements(p) loop
    update public.shop_products set menu_no = nullif(left(btrim(coalesce(x->>'menu_no','')), 8), '') where id = (x->>'id')::uuid
      and menu_no is distinct from nullif(left(btrim(coalesce(x->>'menu_no','')), 8), '');
    if found then n := n + 1; end if;
  end loop;
  return n;
end $f$;
revoke all on function public.shop_menu_numbers(jsonb) from public, anon;
grant execute on function public.shop_menu_numbers(jsonb) to authenticated;
notify pgrst, 'reload schema';
