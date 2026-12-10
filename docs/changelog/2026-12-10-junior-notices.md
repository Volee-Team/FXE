# 2026-12-10: a parent hears a sign-up and a declined drop-in

Question 186 left two moments silent: Tara gave words for an approved drop-in
only. John approved the wording on 2026-12-10 ("what you have sound good").

- `20261210000006_junior_notices.sql`: the trigger function
  `junior_signup_notice` tells the account that booked, about the child, when
  a sign-up goes through, from the parent's own sign-up or Tara's add: "Quinn
  is in Red Dot, Mondays at 4:00 PM, starting Jan 4." (a program named by its
  weekday says it once). `admin_decide_dropin` now tells the parent a decline:
  "Quinn's drop-in on Mon Jan 11 wasn't approved." A deleted account hears
  neither.
- Tests: `tests/sql/junior_notices.sql` (5 checks) and `junior_dropins` d6i,
  which had pinned "a decline tells no one" and now pins the words. Red four
  times, one break each: the weekday twice, no deleted-account check, no
  decline notice, no trigger.
- The sql-auditor (no critical, high or medium): "starting" now names the
  first class still to come, so a parent joining in week three is not told a
  past date (s5, red with the first date put back); and member status on
  today's pro list is now flipped and checked too (m5, red with a constant).
