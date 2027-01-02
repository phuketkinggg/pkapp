-- Website: privates for more people and coaches (feature private_group_price). The buyer picks how many people and coaches on the
-- prices page; the order is priced here from the package's people and coaches prices (private.group_ratio), never by the page,
-- and the package and the first private remember how many.
alter table public.web_pkg_orders add column if not exists people smallint;
alter table public.web_pkg_orders add column if not exists coaches smallint;

do $p$ declare d text; n int; begin
  d := pg_get_functiondef('public.web_pkg_order(jsonb)'::regprocedure);
  if position('private.group_ratio(' in d) > 0 then return; end if;
  n := (length(d) - length(replace(d, 'k.price_thb * q', ''))) / length('k.price_thb * q');
  if position('q int := 1; /* pk_qty */' in d) = 0 or position('  -- the first private, booked now' in d) = 0 or n < 3 or position('private_req, qty)' in d) = 0 then
    raise notice 'web_pkg_order: older version, skipped'; return; end if;
  d := replace(d, 'q int := 1; /* pk_qty */', 'q int := 1; /* pk_qty */ np int := 1; nc int := 1; gr numeric := 1; kp int;');
  d := replace(d, '  -- the first private, booked now', '  -- more people or coaches on a private (feature private_group_price): the package''s own prices for that group
  if coalesce(p->>''people'', ''1'') ~ ''^\d{1,2}$'' then np := greatest((p->>''people'')::int, 1); end if;
  if coalesce(p->>''coaches'', ''1'') ~ ''^\d{1,2}$'' then nc := greatest((p->>''coaches'')::int, 1); end if;
  if np > 1 or nc > 1 then
    if not (''Privates'' = any (coalesce(k.covers, ''{}''))) then raise exception ''People and coaches can only be chosen for privates.''; end if;
    gr := private.group_ratio(k.id, np, nc);
    if gr is null then raise exception ''That number of people and coaches cannot be bought online. WhatsApp us and we will set it up.''; end if;
  end if;
  kp := case when gr = 1 then k.price_thb else (round(k.price_thb * gr / 10) * 10)::int end;
  -- the first private, booked now');
  d := replace(d, 'k.price_thb * q', 'kp * q');
  d := replace(d, 'k.name || case when q > 1 then '' x '' || q else '''' end', 'k.name || case when np > 1 or nc > 1 then '', '' || private.group_label(np, nc) else '''' end || case when q > 1 then '' x '' || q else '''' end');
  d := replace(d, 'private_req, qty)', 'private_req, qty, people, coaches)');
  d := replace(d, 'pr, q) returning id into oid;', 'pr, q, case when np > 1 or nc > 1 then np end, case when np > 1 or nc > 1 then nc end) returning id into oid;');
  if position('private.group_ratio(' in d) = 0 or position('pr, q, case when np' in d) = 0 then raise exception 'web_pkg_order patch did not apply'; end if;
  execute d;
end $p$;

-- paid: the package remembers the people and coaches, with them in its name
do $p$ declare d text; begin
  d := pg_get_functiondef('private.web_pkg_paid(uuid,text,integer)'::regprocedure);
  if position('o.coaches' in d) > 0 then return; end if;
  if position('    returning id into pid;' in d) = 0 then raise notice 'web_pkg_paid: older version, skipped'; return; end if;
  d := replace(d, '    returning id into pid;', '    returning id into pid;
  if coalesce(o.people, 1) > 1 or coalesce(o.coaches, 1) > 1 then
    update public.purchases set people = o.people, coaches = o.coaches,
      package_name = package_name || '', '' || private.group_label(coalesce(o.people, 1), coalesce(o.coaches, 1)) where id = pid;
  end if;');
  if position('o.coaches' in d) = 0 then raise exception 'web_pkg_paid patch did not apply'; end if;
  execute d;
end $p$;

-- the first private booked with the order: how many people (the desk adds the other coaches when confirming)
do $p$ declare d text; begin
  d := pg_get_functiondef('private.web_pkg_private(uuid)'::regprocedure);
  if position('o.people' in d) > 0 then return; end if;
  if position('    returning id into v_id;' in d) = 0 then raise notice 'web_pkg_private: older version, skipped'; return; end if;
  d := replace(d, '    returning id into v_id;', '    returning id into v_id;
    if coalesce(o.people, 1) > 1 then update public.privates set people = o.people where id = v_id; end if;');
  if position('o.people' in d) = 0 then raise exception 'web_pkg_private patch did not apply'; end if;
  execute d;
end $p$;
notify pgrst, 'reload schema';
