-- Apple only allows a new push sign-in token about every 20 minutes. Each copy of a server function made its own,
-- so Apple refused them (TooManyProviderTokenUpdates) and iPhones missed their notifications.
-- Now the token is kept here and shared by every function for up to 45 minutes.
-- Safe to run again.

create table if not exists private.push_tokens (name text primary key, tok text not null, at timestamptz not null default now());
revoke all on private.push_tokens from public, anon, authenticated;

create or replace function public.push_token_get(p_name text, p_max_age int) returns jsonb
language sql stable security definer set search_path = '' as $f$
  select jsonb_build_object('tok', t.tok, 'age', extract(epoch from now() - t.at)::int)
  from private.push_tokens t where t.name = p_name and t.at > now() - make_interval(secs => p_max_age)
$f$;
revoke all on function public.push_token_get(text, int) from public, anon, authenticated;
grant execute on function public.push_token_get(text, int) to service_role;

create or replace function public.push_token_set(p_name text, p_tok text) returns void
language sql security definer set search_path = '' as $f$
  insert into private.push_tokens (name, tok, at) values (p_name, p_tok, now())
  on conflict (name) do update set tok = excluded.tok, at = excluded.at
$f$;
revoke all on function public.push_token_set(text, text) from public, anon, authenticated;
grant execute on function public.push_token_set(text, text) to service_role;

notify pgrst, 'reload schema';
