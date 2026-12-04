delete from mf.template where name like 'stripe_bill:%';
insert into mf.template (ord, phase, kind, name, sql) values (407601, 4, 'patch', 'stripe_bill:407601', $TPL$create or replace function __Q__.stripe_bill_paid(p_cid uuid, p_session text, p_amount int, p_method text) returns void
language plpgsql security definer set search_path = '' as $f$
declare o __P__.shop_orders%rowtype; rest int := p_amount; n int := 0; left_over int;
begin
  for o in select * from __P__.shop_orders where customer_id = p_cid and status = 'waiting' order by created_at for update loop
    exit when rest < o.total_thb;
    update __P__.shop_orders set status = 'paid', method = p_method, paid_at = now(),
      stripe_session = case when n = 0 then p_session else p_session || ':' || o.id end,
      shift_id = coalesce(shift_id, (select id from __P__.shop_shifts where closed_at is null and location_id = o.location_id limit 1))
      where id = o.id;
    rest := rest - o.total_thb; n := n + 1;
  end loop;
  if rest > 0 then
    left_over := __Q__.allocate_customer(p_cid, rest, p_method, case when p_method = 'stripe' then 'Paid online' else null end, case when n = 0 then p_session else p_session || ':bill' end);
    if left_over > 0 then insert into __P__.payments (customer_id, amount_thb, method, note, stripe_session) values (p_cid, left_over, p_method, 'Paid more than owed', p_session || ':extra'); end if;
  end if;
end $f$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1200151, 11, 'patch', 'stripe_bill:1200151', $TPL$revoke all on function __Q__.stripe_bill_paid(uuid, text, int, text) from public, anon, authenticated;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1006301, 10, 'patch', 'stripe_bill:1006301', $TPL$do $p$
declare s text; f regprocedure;
begin
  -- the amount: everything they owe plus the shop sales waiting on their tab
  f := to_regprocedure('__P__.stripe_quote(text,uuid)');
  if f is null then raise notice 'stripe_quote not here, skipped';
  else
    s := pg_get_functiondef(f);
    if position('p_kind = ''bill''' in s) = 0 then
      if position('elsif p_kind = ''purchase'' then' in s) = 0 then raise notice 'stripe_quote is a different version, skipped';
      else
        execute replace(s, 'elsif p_kind = ''purchase'' then', 'elsif p_kind = ''bill'' then
    if not desk and p_id is distinct from me_c then raise exception ''Not allowed.''; end if;
    cid := coalesce(p_id, me_c);
    amt := __Q__.customer_owes(cid) + coalesce((select sum(total_thb) from __P__.shop_orders where customer_id = cid and status = ''waiting''), 0)::int;
    what := ''Amount owed'';
  elsif p_kind = ''purchase'' then');
        if position('p_kind = ''bill''' in pg_get_functiondef(f)) = 0 then raise exception 'stripe_quote patch did not apply'; end if;
      end if;
    end if;
  end if;

  -- recording the payment
  f := to_regprocedure('__P__.stripe_record(text,text,uuid,integer,text)');
  if f is null or to_regprocedure('__Q__.allocate_customer(uuid,integer,text,text,text)') is null then raise notice 'stripe_record not here, skipped';
  else
    s := pg_get_functiondef(f);
    if position('stripe_bill_paid' in s) = 0 then
      if position('elsif p_kind = ''purchase'' then' in s) = 0 then raise notice 'stripe_record is a different version, skipped';
      else
        execute replace(s, 'elsif p_kind = ''purchase'' then', 'elsif p_kind = ''bill'' then
    perform __Q__.stripe_bill_paid(p_id, p_session, p_amount, p_method);
  elsif p_kind = ''purchase'' then');
        if position('stripe_bill_paid' in pg_get_functiondef(f)) = 0 then raise exception 'stripe_record patch did not apply'; end if;
      end if;
    end if;
  end if;

  -- a card fee on a whole-bill payment belongs to the customer, like 'customer'
  f := to_regprocedure('__P__.stripe_fee_record(text,text,uuid,integer)');
  if f is not null then
    s := pg_get_functiondef(f);
    if position('p_kind in (''customer'',''bill'')' in s) = 0 and position('elsif p_kind = ''customer'' then' in s) > 0 then
      execute replace(s, 'elsif p_kind = ''customer'' then', 'elsif p_kind in (''customer'',''bill'') then');
    end if;
  end if;
end $p$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'stripe_bill:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
