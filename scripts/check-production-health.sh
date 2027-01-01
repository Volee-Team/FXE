#!/bin/bash
# check-production-health.sh: things that have gone wrong in production and
# that no screen shows anyone. Reads the database in $DB_URL, writes nothing.
#
# 2026-12-18: the first crash report from a member's phone reached
# app_diagnostics and nobody was told. An audit found it five days later, and it
# was read four days after that: the crash reporter itself, on a deep report.
#
# Prints key|title|detail, one line per problem, and nothing when all is well:
#   app-<version>-<kind>  the app reported a crash, a freeze or an answer from
#                         the server it could not read (last 7 days)
#   stuck-charges         a charge neither went through nor failed in 2 hours
#   lost-notices          3 or more notifications in a day reached no phone,
#                         for a reason other than "no phone is signed up"
#   resend-stopped        the job that sends failed notifications again has not
#                         finished a run in an hour (20270101000001)
# No names, no ids, no message text: the repository and its issues are public.
# A version string comes from a phone, so only digits and dots are printed.
#
# Before the real question it asks the same one of made-up rows with each
# problem in them, and exits 1 unless it finds exactly those. A check that has
# stopped working must not look like a quiet day.
set -uo pipefail
[ -n "${DB_URL:-}" ] || { echo "DB_URL is not set" >&2; exit 1; }
ask() {  # reports, payments, notifications, now, runs of the resend job
  psql "$DB_URL" -Xq -v ON_ERROR_STOP=1 -At -F '|' <<SQL
begin transaction read only;
select 'app-' || v || '-' || kind,
       'The app reported a ' || case kind when 'hang' then 'freeze' when 'unreadable' then 'server answer it cannot read' else 'crash' end || ' on version ' || v,
       count(*) || ' report(s) in the last 7 days'
from (select kind, coalesce(nullif(regexp_replace(left(app_version, 12), '[^0-9.]', '', 'g'), ''), 'unknown') as v
      from $1 where kind in ('crash', 'hang', 'unreadable') and received_at > $4 - interval '7 days') r
group by v, kind
union all
select 'stuck-charges', 'Card charges that never finished', count(*) || ' charge(s) waiting more than 2 hours'
from $2 where status::text in ('pending', 'processing') and created_at < $4 - interval '2 hours'
having count(*) > 0
union all
select 'lost-notices', 'Notifications are not reaching phones', count(*) || ' in the last day'
from $3 where delivered_at is null and delivery_error is distinct from 'no_device'
  and created_at between $4 - interval '1 day' and $4 - interval '30 minutes'
having count(*) >= 3
union all
select 'no-phones', 'Most notifications find no phone', count(*) filter (where delivery_error = 'no_device') || ' of ' || count(*) || ' in the last day'
from $3 where created_at between $4 - interval '1 day' and $4 - interval '30 minutes'
having count(*) filter (where delivery_error = 'no_device') >= 20
   and count(*) filter (where delivery_error = 'no_device') > count(*) / 2
union all
select 'resend-stopped', 'Failed notifications are not being sent again', 'no finished run in the last hour'
from $5 having count(*) > 0
  and coalesce(max(end_time) filter (where status = 'succeeded'), '-infinity') < $4 - interval '1 hour'
order by 1;
commit;
SQL
}
psql "$DB_URL" -Xqc "select 1" >/dev/null || { echo "the database did not answer" >&2; exit 1; }
at="timestamptz '2026-12-18 13:00+00'"
reports="(values
  ('crash', '1.1.1', timestamptz '2026-12-18 12:50+00'), ('crash', '1.1.1', timestamptz '2026-12-17 12:50+00'),
  ('hang',  '1.1.2|x', timestamptz '2026-12-16 12:50+00'), ('disk', '1.1.2', timestamptz '2026-12-18 12:50+00'),
  ('unreadable', '1.1.4', timestamptz '2026-12-18 12:50+00'),
  ('crash', '1.0.0', timestamptz '2026-12-01 12:50+00')) r(kind, app_version, received_at)"
payments="(values
  ('processing', timestamptz '2026-12-18 09:00+00'), ('pending', timestamptz '2026-12-18 12:30+00'),
  ('failed', timestamptz '2026-12-01 09:00+00'), ('succeeded', timestamptz '2026-12-01 09:00+00')) p(status, created_at)"
notices="(select null::timestamptz as delivered_at, 'no_device' as delivery_error, timestamptz '2026-12-18 08:00+00' as created_at
  from generate_series(1, 20) union all select * from (values
  (null::timestamptz, 'BadDeviceToken', timestamptz '2026-12-18 09:00+00'), (null, null, timestamptz '2026-12-18 09:00+00'),
  (null, 'apns_not_configured', timestamptz '2026-12-18 10:00+00'), (null, 'no_device', timestamptz '2026-12-18 09:00+00'),
  (null, null, timestamptz '2026-12-18 12:45+00'), (timestamptz '2026-12-18 09:01+00', null, timestamptz '2026-12-18 09:00+00')
  ) v) n"
runs="(values
  ('succeeded', timestamptz '2026-12-18 11:55+00'), ('failed', timestamptz '2026-12-18 12:55+00')) j(status, end_time)"
want='app-1.1.1-crash|The app reported a crash on version 1.1.1|2 report(s) in the last 7 days
app-1.1.2-hang|The app reported a freeze on version 1.1.2|1 report(s) in the last 7 days
app-1.1.4-unreadable|The app reported a server answer it cannot read on version 1.1.4|1 report(s) in the last 7 days
lost-notices|Notifications are not reaching phones|3 in the last day
no-phones|Most notifications find no phone|21 of 25 in the last day
resend-stopped|Failed notifications are not being sent again|no finished run in the last hour
stuck-charges|Card charges that never finished|1 charge(s) waiting more than 2 hours'
proof=$(ask "$reports" "$payments" "$notices" "$at" "$runs")
if [ "$proof" != "$want" ]; then
  echo "this check no longer finds the made-up problems (got: $(echo ${proof:-nothing}))" >&2; exit 1
fi
ask public.app_diagnostics public.payments public.notifications "now()" \
  "(select d.status, d.end_time from cron.job_run_details d join cron.job j using (jobid) where j.jobname = 'resend-failed-pushes') j"
