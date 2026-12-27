-- Automatic messages: an optional "private" tag for everyone who books a private (not only first time single privates),
-- so a "Privates" group can get a message before every private. Set it in app_settings auto_tags, for example {"private":"privates"}.
-- Patch: adds the block to private.auto_tag_run() once; skips where the function is another version.
do $$ declare d text; begin
  if to_regprocedure('private.auto_tag_run()') is null then raise notice 'no automatic messages here, skipped'; return; end if;
  d := pg_get_functiondef('private.auto_tag_run()'::regprocedure);
  if position('c->>''private''' in d) > 0 then return; end if;
  d := replace(d, '  return n;
end', '  t := lower(nullif(btrim(c->>''private''), ''''));
  if t is not null then
    update public.customers cu set tags = array_append(coalesce(cu.tags, ''{}''), t)
    where not (coalesce(cu.tags, ''{}'') @> array[t]) and not coalesce(cu.is_agency, false)
      and exists (select 1 from public.privates p where p.customer_id = cu.id and coalesce(p.status, '''') <> ''cancelled'' and p.created_at > now() - interval ''2 days'');
    get diagnostics k = row_count; n := n + k;
  end if;
  return n;
end');
  if position('c->>''private''' in d) = 0 then raise notice 'auto_tag_run is another version here, skipped'; else execute d; end if;
end $$;
-- Group tags in the app keep the new "private" tag when saved
do $$ declare d text; begin
  if to_regprocedure('public.auto_tags_set(jsonb)') is null then return; end if;
  d := pg_get_functiondef('public.auto_tags_set(jsonb)'::regprocedure);
  if position('p->>''private''' in d) > 0 then return; end if;
  d := replace(d, '''agency'', lower(left(btrim(coalesce(p->>''agency'','''')), 30)))', '''agency'', lower(left(btrim(coalesce(p->>''agency'','''')), 30)), ''private'', lower(left(btrim(coalesce(p->>''private'','''')), 30)))');
  if position('p->>''private''' in d) = 0 then raise notice 'auto_tags_set is another version here, skipped'; else execute d; end if;
end $$;
