-- Tours and tickets: a separate "Show on the website" switch per tour, off by default,
-- so a tour can be sold at the desk before it goes on the website.
do $$
declare src text;
begin
  if to_regclass('public.ticket_events') is null then raise notice 'no tickets here, skipped'; return; end if;
  alter table public.ticket_events add column if not exists on_web boolean not null default false;
  select pg_get_functiondef('public.ticket_web_list'::regproc) into src;
  if src is null then raise notice 'ticket_web_list missing, skipped'; return; end if;
  if position('e.on_web' in src) > 0 then raise notice 'already applied'; return; end if;
  if position('where e.active and' in src) = 0 then raise notice 'older ticket_web_list, skipped'; return; end if;
  execute replace(src, 'where e.active and', 'where e.active and e.on_web and');
  if position('e.on_web' in pg_get_functiondef('public.ticket_web_list'::regproc)) = 0 then raise exception 'tours_on_web patch did not apply'; end if;
end $$;
notify pgrst, 'reload schema';
