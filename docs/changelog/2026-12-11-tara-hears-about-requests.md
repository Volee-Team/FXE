# 2026-12-11: Tara hears about requests

Issue #203, ask 1. Tara said "Just need to see the requests": a parent's
program approval request, or drop-in request, sat until she happened to open
Action Needed. Alex agreed, and she has been told it is coming.

Now a new request tells every admin with a notification, and so a push to
her phone, as a late request already does:

- A program approval request: "Maria Alvarez asked to approve Quinn for
  Junior Elite." Only the first tap: not a second tap, a note added to a
  request still waiting, a request after she decided, or her own preapproval.
- A drop-in request: "Maria Alvarez asked to drop Quinn into Orange Dot on
  Mon Jan 11 and Mon Jan 18." Once per request, naming the dates it added;
  asking again for a date already asked for tells nobody.

A parent's note is never in the words. The words are our default until Tara
answers question 196. The push function sends the row's words as they are,
so no app build is needed.

Tapping one opens the app and marks it read. It opens no page: the app's
tap on a child is wired only for a player with a level request, so Tara goes
to Action Needed or the Juniors tab as before.

Migration `20261211000004`. Test: `tara_request_notifications.sql`, 28
checks, 17 red before the migration and all green after. Each rule was
broken once and its rows went red: telling on every tap, telling on an added
note, telling once per date, telling on every drop-in call, the note in the
words, and telling the parent too.

The review, fixed in the same migration. A parent could add a child, ask,
remove it and repeat, or ask for a drop-in, cancel and ask again, and put
their own child's name on Tara's lock screen without end: now a parent's
requests tell her at most 10 times in any 24 hours, program and drop-in
requests together, and past that the request still saves without a notice
(`junior_request_alert_allowed`, internal). The probe grew to 36 checks: the
cap rows (3 red before, each of five ways to break the cap red), and fixed
2038 dates with a literal "Mon Jan 4" (red with the leading zero back). New
race probe `request_notify_race.sh`: two identical first taps at once tell
each admin once, for a program approval and a drop-in (red with a check
before the insert: each admin told twice). The words are ours, as all
admin-facing words are (`docs/notifications.md`); question 196 offers them
to Tara.

The re-audit, fixed: the 24-hour window is pinned (notices 23 hours old
still count, 25 hours old do not; red with the window removed or cut to an
hour), and the cap is exact under concurrency: each parent's count waits on
an advisory lock (`request_notify_race.sh`: 5 requests at once from 9 give
exactly 10; 14 without the lock).
