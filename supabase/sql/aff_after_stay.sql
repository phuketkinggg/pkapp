-- Partners earn on rooms after the stay (feature aff_after_stay): while it is on, a room booked through a partner's link
-- counts as earned only once the guest has finished their stay (checked out, or the check-out day has passed while staying).
-- Until then it shows as coming. With the feature off, it works as before: earned once the guest arrives.
-- Safe to run again; skips where a database has no affiliates or no feature switches.

do $p$
begin
  if to_regprocedure('private.aff_state(public.stays)') is null then raise notice 'aff_state not here, skipped'; return; end if;
  if to_regprocedure('private.feature(text,boolean)') is null then raise notice 'private.feature not here, skipped'; return; end if;
  execute $f$
create or replace function private.aff_state(s public.stays) returns text language sql stable set search_path to '' as $q$
  select case
    when s.status = 'cancelled' then 'cancelled'
    when private.feature('aff_after_stay', false) then
      case when s.status = 'out' or (s.status = 'in' and s.check_out < private.bkk_today()) then 'earned' else 'coming' end
    when s.status = 'booked' and s.check_in > private.bkk_today() then 'coming'
    else 'earned' end
$q$;
$f$;
  if position('aff_after_stay' in pg_get_functiondef('private.aff_state(public.stays)'::regprocedure)) = 0 then raise exception 'aff_state patch did not apply'; end if;
end $p$;

notify pgrst, 'reload schema';
