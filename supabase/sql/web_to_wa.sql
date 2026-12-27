-- Website chats move to WhatsApp (feature web_to_wa): when a website visitor has left and gave a phone number,
-- the chat becomes a WhatsApp chat with that number (or joins the WhatsApp chat already there), so replies go to their WhatsApp
-- and their answers come back into the same chat. Replies after WhatsApp's 24 hours go as the approved follow-up message (meta function).
create or replace function public.chat_to_wa(p_chat uuid) returns uuid
language plpgsql security definer set search_path to '' as $f$
declare c public.chats; d text; w uuid;
begin
  if not private.feature('web_to_wa', false) then raise exception 'Moving website chats to WhatsApp is switched off (Settings, Features).'; end if;
  if not private.any_staff() then raise exception 'Only the team can do this.'; end if;
  select * into c from public.chats where id = p_chat for update;
  if c.id is null then raise exception 'That chat is gone.'; end if;
  if c.kind = 'wa' then return c.id; end if;
  if c.kind <> 'web' then raise exception 'Only website chats can move to WhatsApp.'; end if;
  d := regexp_replace(coalesce(nullif(c.visitor_contact, ''), (select phone from public.customers where id = c.customer_id), ''), '[^0-9]', '', 'g');
  if coalesce(c.visitor_contact, '') ~ '@' and length(d) < 8 then d := regexp_replace(coalesce((select phone from public.customers where id = c.customer_id), ''), '[^0-9]', '', 'g'); end if;
  if d ~ '^0' then d := '66' || substr(d, 2); end if;
  if length(d) < 8 or length(d) > 15 then raise exception 'This visitor did not leave a phone number for WhatsApp.'; end if;
  select id into w from public.chats where kind = 'wa' and social_id = d;
  if w is null then
    update public.chats set kind = 'wa', social_id = d, last_at = greatest(coalesce(last_at, now()), now()) where id = c.id;
    return c.id;
  end if;
  -- they already have a WhatsApp chat: bring the website messages into it
  update public.chat_messages set chat_id = w where chat_id = c.id;
  update public.ai_bookings set chat_id = w where chat_id = c.id;
  update public.chats set customer_id = coalesce(customer_id, c.customer_id), visitor_name = coalesce(visitor_name, c.visitor_name), last_at = now() where id = w;
  delete from public.chats where id = c.id;
  return w;
end $f$;
revoke all on function public.chat_to_wa(uuid) from public, anon;
grant execute on function public.chat_to_wa(uuid) to authenticated;
notify pgrst, 'reload schema';
