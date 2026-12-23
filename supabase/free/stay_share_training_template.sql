insert into mf.template (ord, phase, kind, name, sql) values (1009101, 10, 'patch', 'stay_share_training:1009101', $TPL$do $do$
declare d text; n text;
begin
  select pg_get_functiondef('__P__.stay_share'::regproc) into d;
  if d is null or position('second guest training' in d) > 0 then raise notice 'stay_share: already done or missing'; return; end if;
  if position('update __P__.stays set guest_ids = array_remove(guest_ids, p_customer) where id = p_stay;' in d) = 0 then raise notice 'stay_share: other version, skipped'; return; end if;
  n := replace(d, '      where id = p_stay;
  else',
'      where id = p_stay;
    -- second guest training: the group training bought for the second guest moves to their name
    update __P__.purchases set customer_id = p_customer where id = (select k.id from __P__.purchases k where k.for_stay = p_stay and k.customer_id = s.customer_id
      and not k.cancelled and k.refunded_at is null and k.covers @> array[''Muay Thai''] order by k.created_at limit 1)
      and not exists (select 1 from __P__.purchases x where x.for_stay = p_stay and x.customer_id = p_customer and x.covers @> array[''Muay Thai''] and not x.cancelled);
  else');
  n := replace(n, '    update __P__.stays set guest_ids = array_remove(guest_ids, p_customer) where id = p_stay;',
'    update __P__.stays set guest_ids = array_remove(guest_ids, p_customer) where id = p_stay;
    update __P__.purchases set customer_id = s.customer_id where for_stay = p_stay and customer_id = p_customer and covers @> array[''Muay Thai''];');
  if n = d then raise notice 'stay_share: nothing changed'; return; end if;
  execute n;
end $do$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'stay_share_training:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
