-- Arriving tomorrow (coach brief): a guest whose stay that day was cancelled no longer shows, even if their arrival form still has the date.
do $$
declare src text;
begin
  if to_regprocedure('public.coach_brief(date)') is null then raise notice 'no coach_brief here, skipped'; return; end if;
  src := pg_get_functiondef('public.coach_brief(date)'::regprocedure);
  if position('s3.status = ''cancelled''' in src) > 0 then raise notice 'already applied'; return; end if;
  if position('(s.id is not null or p.arrival = p_day)' in src) = 0 then raise notice 'older coach_brief, skipped'; return; end if;
  execute replace(src, '(s.id is not null or p.arrival = p_day)',
    '(s.id is not null or (p.arrival = p_day and not exists (select 1 from public.stays s3 where s3.customer_id = c.id and s3.check_in = p_day and s3.status = ''cancelled'')))');
  if position('s3.status = ''cancelled''' in pg_get_functiondef('public.coach_brief(date)'::regprocedure)) = 0 then raise exception 'brief_no_cancelled did not apply'; end if;
end $$;
