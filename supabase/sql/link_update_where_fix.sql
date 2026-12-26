-- Saving the WhatsApp and Facebook/Instagram connection failed with "UPDATE requires a WHERE clause":
-- the server refuses an update with no where, so wa_set and meta_link_set (one row tables) never saved.
-- Adds "where id" to both. Patches the function in place and checks it applied; skips where it is missing or already fixed.
do $do$
declare d text; n text;
begin
  -- wa_set
  if to_regprocedure('public.wa_set(jsonb)') is not null then
    d := pg_get_functiondef('public.wa_set(jsonb)'::regprocedure);
    if d !~ 'else connected_at end where id;' then
      n := replace(d, 'else connected_at end;', 'else connected_at end where id;');
      if n = d then raise notice 'wa_set: pattern not found, skipped';
      else
        execute n;
        if pg_get_functiondef('public.wa_set(jsonb)'::regprocedure) !~ 'where id;' then raise exception 'wa_set patch did not apply'; end if;
      end if;
    end if;
  end if;
  -- meta_link_set
  if to_regprocedure('public.meta_link_set(jsonb)') is not null then
    d := pg_get_functiondef('public.meta_link_set(jsonb)'::regprocedure);
    if d !~ 'updated_at = now\(\) where id;' then
      n := replace(d, 'updated_at = now();', 'updated_at = now() where id;');
      if n = d then raise notice 'meta_link_set: pattern not found, skipped';
      else
        execute n;
        if pg_get_functiondef('public.meta_link_set(jsonb)'::regprocedure) !~ 'where id;' then raise exception 'meta_link_set patch did not apply'; end if;
      end if;
    end if;
  end if;
end $do$;
