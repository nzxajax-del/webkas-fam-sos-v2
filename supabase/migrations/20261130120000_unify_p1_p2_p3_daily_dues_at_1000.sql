-- Unify P1, P2, and P3 daily dues at 1,000 UIC from the next WIB day.
-- Keep the internal P2/P3 rank codes for backward compatibility and member history.
-- Existing daily_dues_log, wallet balances, arrears, and prior rate history are untouched.
insert into private.rank_dues_rate_history (rank_code, effective_from, daily_amount)
select r.rank_code, (now() at time zone 'Asia/Jakarta')::date + 1, 1000
from (values ('P1'), ('P2'), ('P3')) as r(rank_code)
on conflict (rank_code, effective_from)
do update set daily_amount = excluded.daily_amount, created_at = now();
