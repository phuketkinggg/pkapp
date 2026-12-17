insert into mf.template (ord, phase, kind, name, sql) values (309502, 3, 'patch', 'staff_breaks:309502', $TPL$alter table __P__.staff add column if not exists break_start time;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309503, 3, 'patch', 'staff_breaks:309503', $TPL$alter table __P__.staff add column if not exists break_end time;$TPL$);
insert into mf.template (ord, phase, kind, name, sql) values (309504, 3, 'patch', 'staff_breaks:309504', $TPL$grant select (break_start, break_end) on __P__.staff to authenticated;$TPL$);
