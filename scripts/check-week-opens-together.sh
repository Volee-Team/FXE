#!/bin/bash
# check-week-opens-together.sh: weeks whose published adult clinics do not all
# open for sign-up at the same time. Reads the database in $DB_URL and writes
# nothing.
#
# 2026-12-22: Christmas week was set to open at 2:30 PM. Eleven clinics added
# afterwards kept the normal Thursday time, and the first to notice was Tara,
# at 2:44. The laptop now gives a new clinic its week's times (PR #223). This
# looks at the result, whatever made it. In the nine weeks before, one week
# mixed times: the week the public time moved to noon.
#
# Prints week|clinics|clinics on the less common times, and nothing when all
# is well. No names, no times: the repository, its issues and logs are public.
#
# Before the real question it asks the same one of four made-up weeks, one of
# them broken the way 12-22 was, and exits 1 unless it finds exactly the wrong
# ones.
# A check that has stopped working must not look like a quiet week.
set -uo pipefail
[ -n "${DB_URL:-}" ] || { echo "DB_URL is not set" >&2; exit 1; }
ask() {
  psql "$DB_URL" -Xq -v ON_ERROR_STOP=1 -At -F '|' <<SQL
begin transaction read only;
with upcoming as (
  select public.service_week_start(starts_at) as week, member_opens_at, public_opens_at
  from $1
  where status::text = 'published' and audience::text <> 'juniors' and starts_at > $2
), sets as (
  select week, count(*) as n from upcoming group by week, member_opens_at, public_opens_at
)
select to_char(week, 'YYYY-MM-DD'), sum(n), sum(n) - max(n)
from sets group by week having count(*) > 1 order by week;
commit;
SQL
}
psql "$DB_URL" -Xqc "select 1" >/dev/null || { echo "the database did not answer" >&2; exit 1; }
# Week of Sunday 2026-12-27: two clinics at 2:30 PM and one left at Thursday
# 8:00, with a draft and a junior class that must not count. Week of 2027-01-03:
# two clinics that agree. Then a week where only the member time differs, and
# one where only the public time does.
made_up="(values
  ('published','coed',   timestamptz '2026-12-27 15:00-05', timestamptz '2026-12-22 14:30-05', timestamptz '2026-12-23 08:00-05'),
  ('published','ladies', timestamptz '2027-01-02 21:00-05', timestamptz '2026-12-22 14:30-05', timestamptz '2026-12-23 08:00-05'),
  ('published','ladies', timestamptz '2026-12-29 09:00-05', timestamptz '2026-12-24 08:00-05', timestamptz '2026-12-25 12:00-05'),
  ('draft',    'ladies', timestamptz '2026-12-29 09:00-05', timestamptz '2026-12-01 08:00-05', timestamptz '2026-12-02 12:00-05'),
  ('published','juniors',timestamptz '2026-12-29 16:00-05', timestamptz '2026-12-01 08:00-05', timestamptz '2026-12-02 12:00-05'),
  ('published','coed',   timestamptz '2027-01-03 15:00-05', timestamptz '2026-12-31 08:00-05', timestamptz '2027-01-01 12:00-05'),
  ('published','men',    timestamptz '2027-01-06 19:00-05', timestamptz '2026-12-31 08:00-05', timestamptz '2027-01-01 12:00-05'),
  ('published','coed',   timestamptz '2027-01-10 15:00-05', timestamptz '2027-01-07 08:00-05', timestamptz '2027-01-08 12:00-05'),
  ('published','men',    timestamptz '2027-01-13 19:00-05', timestamptz '2027-01-07 09:00-05', timestamptz '2027-01-08 12:00-05'),
  ('published','coed',   timestamptz '2027-01-17 15:00-05', timestamptz '2027-01-14 08:00-05', timestamptz '2027-01-15 12:00-05'),
  ('published','men',    timestamptz '2027-01-20 19:00-05', timestamptz '2027-01-14 08:00-05', timestamptz '2027-01-15 08:00-05')
) c(status, audience, starts_at, member_opens_at, public_opens_at)"
proof=$(ask "$made_up" "timestamptz '2026-12-22 12:00-05'")
if [ "$proof" != $'2026-12-27|3|1\n2027-01-10|2|1\n2027-01-17|2|1' ]; then
  echo "this check no longer finds the 2026-12-22 mistake (got: $(echo ${proof:-nothing}))" >&2; exit 1
fi
ask public.clinics "now()"
