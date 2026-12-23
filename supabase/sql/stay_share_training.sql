-- Second guest training: when a second guest is linked to a room (stay_share), the group training bought for them with the stay
-- (an extra on the stay that covers Muay Thai, on the booker's name) moves to their name, so they can check in themselves.
-- Unlinking moves it back. Edits stay_share in place; skips a database whose stay_share is a different version.
do $do$
declare d text; n text;
begin
  select pg_get_functiondef('public.stay_share'::regproc) into d;
  if d is null or position('second guest training' in d) > 0 then raise notice 'stay_share: already done or missing'; return; end if;
  if position('update public.stays set guest_ids = array_remove(guest_ids, p_customer) where id = p_stay;' in d) = 0 then raise notice 'stay_share: other version, skipped'; return; end if;
  n := replace(d, '      where id = p_stay;
  else',
'      where id = p_stay;
    -- second guest training: the group training bought for the second guest moves to their name
    update public.purchases set customer_id = p_customer where id = (select k.id from public.purchases k where k.for_stay = p_stay and k.customer_id = s.customer_id
      and not k.cancelled and k.refunded_at is null and k.covers @> array[''Muay Thai''] order by k.created_at limit 1)
      and not exists (select 1 from public.purchases x where x.for_stay = p_stay and x.customer_id = p_customer and x.covers @> array[''Muay Thai''] and not x.cancelled);
  else');
  n := replace(n, '    update public.stays set guest_ids = array_remove(guest_ids, p_customer) where id = p_stay;',
'    update public.stays set guest_ids = array_remove(guest_ids, p_customer) where id = p_stay;
    update public.purchases set customer_id = s.customer_id where for_stay = p_stay and customer_id = p_customer and covers @> array[''Muay Thai''];');
  if n = d then raise notice 'stay_share: nothing changed'; return; end if;
  execute n;
end $do$;
