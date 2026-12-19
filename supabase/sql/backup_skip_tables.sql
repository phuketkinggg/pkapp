-- Nightly backup: skip large tables that are not business records (the website visit log).
-- On live the visit log grew to 67,000 rows and the backup hit the 2 minute limit every night from 11 Dec 2026.
-- Which tables to skip is a setting: app_settings key 'backup_skip' (comma separated table names).
-- Default when the setting is missing: site_events.
-- Only replaces the function where it is still the original version (md5 check), so free gym variants are left alone.
do $patch$
begin
  if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'private' and p.proname = 'take_backup'
                   and md5(p.prosrc) in ('b138a722f209d245899592d47ba4878a')) then
    if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
               where n.nspname = 'private' and p.proname = 'take_backup' and p.prosrc like '%backup_skip%') then
      raise notice 'take_backup already patched';
    else
      raise notice 'take_backup is a different version here, skipped';
    end if;
    return;
  end if;
  execute $f$
create or replace function private.take_backup() returns void
language plpgsql security definer set search_path = '' as $fn$
declare
  r record; v jsonb; n integer; out jsonb := '{}'::jsonb; total integer := 0; tcount integer := 0;
  v_slot integer := (extract(doy from (now() at time zone private.tz()))::integer % 14);
  v_skip text[] := coalesce(
    (select array_agg(btrim(x)) from public.app_settings s, unnest(string_to_array(s.value, ',')) x
      where s.key = 'backup_skip' and btrim(x) <> ''),
    array['site_events']);
begin
  for r in select table_name from information_schema.tables
           where table_schema = 'public' and table_type = 'BASE TABLE' and table_name <> all(v_skip)
           order by table_name loop
    execute format('select coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb), count(*) from public.%I t', r.table_name) into v, n;
    out := out || jsonb_build_object(r.table_name, v);
    total := total + n; tcount := tcount + 1;
  end loop;
  insert into private.backups (slot, taken_at, tables, rows, data) values (v_slot, now(), tcount, total, out)
  on conflict (slot) do update set taken_at = excluded.taken_at, tables = excluded.tables, rows = excluded.rows, data = excluded.data;
end $fn$;
$f$;
  if not exists (select 1 from pg_proc where proname = 'take_backup' and prosrc like '%backup_skip%') then
    raise exception 'take_backup patch did not apply';
  end if;
end $patch$;
