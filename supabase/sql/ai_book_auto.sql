-- The AI books privates by itself (feature ai_book_auto, off unless a business turns it on; needs ai_book and ai_reply).
-- The customer picks a free time, the AI asks "shall I book it in?" with their full name and email, and when they say yes the
-- private is booked straight away: the customer is found or added, a free coach is booked (shared fairly), it is marked not paid,
-- and the owner gets a notice in the app and a WhatsApp alert to check it. Group prices: app_settings key ai_book
-- {"prices":{"2":1400,"3":1800},"alert_wa":["66..."]}. One person uses the normal private price.
create or replace function public.ai_booking_auto(p_chat uuid) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare b public.ai_bookings; c public.chats; cu public.customers; v_pack public.purchases%rowtype; v_source uuid; v_price int; v_pid uuid;
  v_msg text; v_cname text; cfg jsonb; v_where text; v_coach uuid;
begin
  if not (private.feature('ai_book', false) and private.feature('ai_book_auto', false)) then return jsonb_build_object('ok', false, 'why', 'off'); end if;
  select * into b from public.ai_bookings where chat_id = p_chat and status = 'waiting' order by created_at desc limit 1 for update;
  if b.id is null then return jsonb_build_object('ok', false, 'why', 'nothing waiting'); end if;
  if nullif(btrim(coalesce(b.name, '')), '') is null then return jsonb_build_object('ok', false, 'why', 'no name'); end if;
  if b.date < private.bkk_today() then return jsonb_build_object('ok', false, 'why', 'date passed'); end if;
  v_coach := b.coach_id;
  if v_coach is null or private.private_clash(v_coach, b.date, b.start_time, b.minutes, null) is not null then
    select x into v_coach from private.ai_book_coaches(b.date, b.start_time, b.minutes) x limit 1;
    if v_coach is null then return jsonb_build_object('ok', false, 'why', 'not free'); end if;
  end if;
  begin cfg := (select value::jsonb from public.app_settings where key = 'ai_book'); exception when others then cfg := '{}'::jsonb; end;
  cfg := coalesce(cfg, '{}'::jsonb);
  select * into c from public.chats where id = b.chat_id;
  v_where := case c.kind when 'wa' then 'WhatsApp' when 'ig' then 'Instagram' when 'fb' then 'Facebook' else 'a chat' end;
  if b.customer_id is not null then select * into cu from public.customers where id = b.customer_id; end if;
  if cu.id is null and c.customer_id is not null then select * into cu from public.customers where id = c.customer_id; end if;
  if cu.id is null and b.email is not null then select * into cu from public.customers where lower(email) = lower(b.email) and not coalesce(is_agency, false) order by created_at limit 1; end if;
  if cu.id is null and b.phone is not null and length(regexp_replace(b.phone, '\D', '', 'g')) >= 8 then
    select * into cu from public.customers where regexp_replace(coalesce(phone, ''), '\D', '', 'g') = regexp_replace(b.phone, '\D', '', 'g') and not coalesce(is_agency, false) order by created_at limit 1; end if;
  if cu.id is null then
    insert into public.customers (name, email, phone, lead_source) values (left(b.name, 120), lower(b.email), left(b.phone, 30), v_where) returning * into cu;
  else
    update public.customers set email = coalesce(email, lower(b.email)), phone = coalesce(nullif(phone, ''), left(b.phone, 30)) where id = cu.id returning * into cu;
  end if;
  if c.id is not null and c.customer_id is null then update public.chats set customer_id = cu.id where id = c.id; end if;
  -- one person may use a pack of privates they already have; groups pay the group price
  if coalesce(b.people, 1) = 1 then
    select p2.* into v_pack from public.purchases p2
      where p2.customer_id = cu.id and 'Privates' = any (p2.covers) and p2.visit_limit is not null and not p2.cancelled
        and (p2.paid or not p2.ordered_in_app) and (p2.expires_on is null or p2.expires_on >= b.date)
        and (select count(*) from public.privates x where x.purchase_id = p2.id and x.status <> 'cancelled') + coalesce(p2.used_before, 0) < p2.visit_limit
      order by p2.expires_on nulls last, p2.created_at limit 1;
  end if;
  select bs.id into v_source from public.booking_sources bs where lower(bs.name) = 'direct' order by bs.name limit 1;
  if v_pack.id is not null then v_price := round((v_pack.price_thb - v_pack.fee_thb - v_pack.tax_thb)::numeric / v_pack.visit_limit);
  elsif coalesce(b.people, 1) > 1 and (cfg -> 'prices' ->> b.people::text) ~ '^\d+$' then v_price := (cfg -> 'prices' ->> b.people::text)::int;
  else select private.addon_for(bs.price_thb, bs.price_local_thb, cu.price_group) into v_price from public.booking_sources bs where bs.id = v_source; end if;
  insert into public.privates (customer_id, coach_id, date, start_time, minutes, source_id, purchase_id, price_thb, coach_pct, status, paid, notes)
    values (cu.id, v_coach, b.date, b.start_time, b.minutes, v_source, v_pack.id, coalesce(v_price, 0),
      coalesce((select s.commission_pct from public.staff s where s.id = v_coach), 50), 'confirmed', v_pack.id is not null,
      left(concat_ws('. ', 'Booked by the AI from ' || v_where, case when b.people > 1 then b.people || ' people' end, b.note), 500))
    returning id into v_pid;
  update public.ai_bookings set status = 'booked', private_id = v_pid, customer_id = cu.id, coach_id = v_coach, decided_at = now(), updated_at = now() where id = b.id;
  select name into v_cname from public.staff where id = v_coach;
  v_msg := 'You are booked in! Private with ' || coalesce(v_cname, 'our coach') || ' on ' || to_char(b.date, 'FMDay FMDD FMMonth') || ' at ' || to_char(b.start_time, 'HH24:MI')
    || case when b.people > 1 then ' for ' || b.people || ' people' else '' end
    || case when v_pack.id is not null then ', from your pack of privates.' when coalesce(v_price, 0) > 0 then ', ' || v_price || ' THB, pay at the front desk when you arrive.' else '.' end
    || ' Please come 10 minutes early. See you then!';
  insert into public.notices (kind, ref_id, customer_id, title, detail) values ('private', v_pid, cu.id,
    'AI booked a private: ' || cu.name || ', ' || to_char(b.date, 'FMDy FMDD Mon') || ' ' || to_char(b.start_time, 'HH24:MI'),
    'Booked from ' || v_where || ' with ' || coalesce(v_cname, 'a coach') || case when b.people > 1 then ', ' || b.people || ' people' else '' end
      || ', ' || coalesce(v_price, 0) || ' THB, ' || case when v_pack.id is not null then 'from their pack' else 'not paid yet' end || '. Check it in Privates, and change or cancel it if needed.');
  return jsonb_build_object('ok', true, 'private_id', v_pid, 'customer_id', cu.id, 'customer', cu.name, 'coach', v_cname, 'date', b.date, 'time', to_char(b.start_time, 'HH24:MI'),
    'people', coalesce(b.people, 1), 'price', coalesce(v_price, 0), 'pack', v_pack.id is not null, 'message', v_msg,
    'alert_wa', coalesce(cfg -> 'alert_wa', '[]'::jsonb));
end $f$;
revoke execute on function public.ai_booking_auto(uuid) from public, anon, authenticated;
notify pgrst, 'reload schema';
