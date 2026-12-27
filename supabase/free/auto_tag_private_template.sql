insert into mf.template (ord, phase, kind, name, sql) values (1010301, 10, 'patch', 'auto_tag_private:1010301', $TPL$do $$ declare d text; begin
  if to_regprocedure('__Q__.auto_tag_run()') is null then raise notice 'no automatic messages here, skipped'; return; end if;
  d := pg_get_functiondef('__Q__.auto_tag_run()'::regprocedure);
  if position('c->>''private''' in d) > 0 then return; end if;
  d := replace(d, '  return n;
end', '  t := lower(nullif(btrim(c->>''private''), ''''));
  if t is not null then
    update __P__.customers cu set tags = array_append(coalesce(cu.tags, ''{}''), t)
    where not (coalesce(cu.tags, ''{}'') @> array[t]) and not coalesce(cu.is_agency, false)
      and exists (select 1 from __P__.privates p where p.customer_id = cu.id and coalesce(p.status, '''') <> ''cancelled'' and p.created_at > now() - interval ''2 days'');
    get diagnostics k = row_count; n := n + k;
  end if;
  return n;
end');
  if position('c->>''private''' in d) = 0 then raise notice 'auto_tag_run is another version here, skipped'; else execute d; end if;
end $$;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (1010302, 10, 'patch', 'auto_tag_private:1010302', $TPL$do $$ declare d text; begin
  if to_regprocedure('__P__.auto_tags_set(jsonb)') is null then return; end if;
  d := pg_get_functiondef('__P__.auto_tags_set(jsonb)'::regprocedure);
  if position('p->>''private''' in d) > 0 then return; end if;
  d := replace(d, '''agency'', lower(left(btrim(coalesce(p->>''agency'','''')), 30)))', '''agency'', lower(left(btrim(coalesce(p->>''agency'','''')), 30)), ''private'', lower(left(btrim(coalesce(p->>''private'','''')), 30)))');
  if position('p->>''private''' in d) = 0 then raise notice 'auto_tags_set is another version here, skipped'; else execute d; end if;
end $$;$TPL$);
do $$ declare g record; r record; begin
  for g in select * from mf.gyms where status = 'ready' loop
    for r in select sql from mf.template where name like 'auto_tag_private:%' order by ord loop
      execute replace(replace(r.sql, '__P__', g.schema_pub), '__Q__', g.schema_priv);
    end loop;
  end loop;
end $$;
notify pgrst, 'reload schema';
