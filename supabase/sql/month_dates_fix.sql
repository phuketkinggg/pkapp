-- Fix: saving a package that runs whole months (with a start date) was refused for staff ("You are not allowed to do that"),
-- because the month check ran with the signed in person's rights. It now runs with the database's own rights.
do $f$ begin
  if to_regprocedure('private.month_dates()') is not null then
    alter function private.month_dates() security definer;
  end if;
end $f$;
