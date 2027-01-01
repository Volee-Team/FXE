# 2026-12-31: a notification that failed is sent again

John: "fix notifications". The push function already tried three times in two
seconds (2026-12-23). Past that, a row kept its error and nobody looked again.

- `resend_failed_pushes` (`20270101000001`) asks for the last hour's again every
  five minutes, by pg_cron, which this turns on. Only failures that can pass:
  no answer, Apple busy or down. Nobody gets one twice: the function skips a
  delivered row and gives Apple the row's id.
- `check-production-health.sh` opens an issue when the job has stopped or is gone.
- The review found a stale "a spot opened" could land after the notice that took
  it back, so a row a newer one has overtaken is left alone; and a push that
  arrived but was not written down could come twice, so the function now tries
  that write three times.
- Rejected: a GitHub schedule (ours run about every five hours), and asking on
  every new notification (nothing would happen at night).

What it will not fix, read on hosted the same day: since 2026-11-11 every push
that did not arrive was `no_device`. 82 of 538 accounts have no phone signed up
for notifications; 26 of them opened the app in the last two weeks.
