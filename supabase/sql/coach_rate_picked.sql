-- Coach own rates only when the customer picks the coach by name (feature coach_rates).
-- "Any free coach" gives a coach who is free: the normal price, even when that coach has their own rate.
-- private_choice keeps picked (true when they chose the coach by name); the website order and its first private use it.
-- The online coach list shows each coach's pack rate too, so the customer sees the top up before paying.
do $p$ declare d text; begin
  d := pg_get_functiondef('private.private_choice(jsonb)'::regprocedure);
  if position('''picked''' in d) > 0 then return; end if;
  d := replace(d, '''any'', anyc,', '''any'', anyc, ''picked'', coalesce((p->>''picked'')::boolean, not anyc),');
  if position('''picked''' in d) = 0 then raise notice 'private_choice: older version, skipped'; return; end if;
  execute d;
end $p$;

do $p$ declare d text; begin
  if to_regprocedure('public.web_pkg_order(jsonb)') is null then return; end if;
  d := pg_get_functiondef('public.web_pkg_order(jsonb)'::regprocedure);
  if position('(pr->>''picked'')' in d) > 0 then return; end if;
  d := replace(d, 'if pr is not null and not coalesce((pr->>''any'')::boolean, false) and', 'if pr is not null and coalesce((pr->>''picked'')::boolean, not coalesce((pr->>''any'')::boolean, true)) and');
  if position('(pr->>''picked'')' in d) = 0 then raise notice 'web_pkg_order: older version, skipped'; return; end if;
  execute d;
end $p$;

do $p$ declare d text; begin
  if to_regprocedure('private.web_pkg_private(uuid)') is null then return; end if;
  d := pg_get_functiondef('private.web_pkg_private(uuid)'::regprocedure);
  if position('(r->>''picked'')' in d) > 0 then return; end if;
  d := replace(d, 'case when coalesce((r->>''any'')::boolean, true) then false end', 'case when not coalesce((r->>''picked'')::boolean, not coalesce((r->>''any'')::boolean, true)) then false end');
  if position('(r->>''picked'')' in d) = 0 then raise notice 'web_pkg_private: older version, skipped'; return; end if;
  execute d;
end $p$;

-- the online coach list: the pack rate next to the own rate
do $p$ declare d text; begin
  d := pg_get_functiondef('public.private_book_slots(date,integer)'::regprocedure);
  if position('private_pack_rate_thb' in d) > 0 then return; end if;
  d := replace(d, '''rate'', (select x.private_rate_thb from public.staff x where x.id = s.id),',
    '''rate'', (select x.private_rate_thb from public.staff x where x.id = s.id), ''pack_rate'', (select x.private_pack_rate_thb from public.staff x where x.id = s.id),');
  if position('private_pack_rate_thb' in d) = 0 then raise notice 'private_book_slots: older version, skipped'; return; end if;
  execute d;
end $p$;

-- the member app: a private booked with "Any free coach" is the normal price, whoever is free.
-- Only for the customer's own request, right after booking it (the app calls it straight away).
create or replace function public.customer_private_any(p_private uuid) returns void
language plpgsql security definer set search_path to '' as $f$
begin
  update public.privates set own_rate = false
   where id = p_private and customer_id = private.customer_id() and status in ('requested', 'confirmed')
     and created_at > now() - interval '5 minutes' and not coalesce(extra_paid, false);
end $f$;
revoke execute on function public.customer_private_any(uuid) from public, anon;
grant execute on function public.customer_private_any(uuid) to authenticated;
notify pgrst, 'reload schema';
