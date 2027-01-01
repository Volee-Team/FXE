# Bugs that got through, and who noticed first

Alex, 2026-12-27: *"How much have we improved? Are we still letting any bugs
slip?"* Nobody could answer with a number. This is the number.

**What counts:** something was wrong after whoever wrote it thought it was
finished. It counts even when it never reached a member: a near miss says as
much as a complaint. A choice Tara changed her mind about is not a bug.

**Add the row in the same pull request as the fix.** `scripts/check-bug-log.sh`
fails a pull request that moves a bug to Fixed in `docs/backlog.md` and adds no
row here (write "(not a bug)" in a backlog row that is a chore). `bash
scripts/check-bug-log.sh` prints the count for each month.

- **Noticed by:** `user` (Tara or a member), `team` (Alex, John, Kat), `luck`
  (someone was looking for something else), `audit`, `review`, `ci`, `test`
  (one that was already there), `watch` (a scheduled job).
- **Kind:** `silent` (failed and told nobody), `requirement` (we guessed, or a
  decision was never built), `tooling` (a test or a script was wrong), `claim`
  (Claude said something untrue), `privacy`, `version` (old app, new server),
  `race`, `time`, `logic`.
- **Days:** how long it was live, `0` when it never was, `?` when nobody knows.
- **Would be caught now by:** the thing that exists today. "Nothing yet" is an
  honest answer, and those rows are the to-do list.

The first 27 rows are a hand-picked sample from the review of 2026-12-27, so
the months before it are not a full count. From 2026-12-27 on, every one goes in.

| Noticed | Noticed by | Kind | Days | What was wrong | Would be caught now by |
|---|---|---|---|---|---|
| 2026-10-30 | user | requirement | 15 | "Waitlist" was decided on 10-15 and never built; the Action Needed box opened nothing | Nothing yet |
| 2026-11-05 | team | claim | 10 | The push key sat on the Mac while the status said "waiting on John"; 48 of 50 pushes failed | `production-watch.yml` |
| 2026-11-05 | luck | requirement | ? | "Beginner - 2.5" was read as a minimum and refused 2.0 players | `scripts/check-guesses.sh` asks for an example a wrong guess would show in |
| 2026-11-06 | user | version | 0 | The server refused members for a reason the app in the store had no words for | `scripts/check-refusal-codes.sh` |
| 2026-11-06 | team | version | ? | A rating edit failed the whole save behind "Check your connection" | `scripts/check-refusal-codes.sh` |
| 2026-12-03 | user | silent | 27 | The fix for the row above dropped the rating quietly, and the screen said saved | Nothing yet |
| 2026-11-06 | user | requirement | ? | Members got a spot after Friday noon, when everyone should join the Waitlist | The registration probe, written from her rule |
| 2026-11-14 | user | race | ? | Stripe's message was answered "received" and recorded nothing; the charge sat at Processing | `production-watch.yml`, after two hours |
| 2026-11-14 | audit | privacy | ? | The live database held permissions no migration wrote | `scripts/hosted-smoke.sh`, for a signed-out caller |
| 2026-11-20 | user | requirement | ? | A decline marked Resolved could never be charged; our unconfirmed default had become the rule | `scripts/check-guesses.sh`, in sight in every new chat |
| 2026-11-20 | user | logic | ? | A canceled duplicate clinic showed to every player | Its probe |
| 2026-12-06 | luck | tooling | ? | The copy check could not see toggle labels, and a count check never matched a wrapped line | `tests/extract-copy-selftest.sh` |
| 2026-12-06 | ci | time | 0 | A date check turned every open pull request red with no warning, twice | `doc-dates.yml` |
| 2026-12-04 | ci | time | 0 | Three tests failed only at midnight or in the first week of a month | Nothing yet |
| 2026-12-03 | ci | tooling | 0 | An iPhone test needed another branch's migration and passed here on a shared database | `scripts/run-ui-tests.sh`, which starts clean |
| 2026-12-09 | user | requirement | 7 | Elite days were live on the server for a week with no screen for them | `scripts/check-rpc-callers.sh` |
| 2026-12-10 | luck | tooling | ? | The probe runner printed ok for a FAIL once its output passed 64 KB | `tests/run-probes-selftest.sh` |
| 2026-12-11 | user | claim | ? | Tara got no alert for junior requests, and four answers from reading code were partly wrong | Nothing yet |
| 2026-12-11 | ci | claim | 0 | A new red test was waved off twice as "the known ones" | `scripts/probe-new-failures.sh` |
| 2026-12-12 | review | tooling | ? | A required check could be satisfied by a skipped copy of itself | `scripts/check-required-checks.sh` |
| 2026-12-21 | audit | privacy | ? | One phone token on two accounts put a member's notices on another member's lock screen | Its probe |
| 2026-12-21 | audit | race | ? | A double-click armed and fired Cancel clinic and Refund | Its browser test |
| 2026-12-22 | team | silent | ? | The prompt log lost 116 of 128 messages and reported no error | `tests/hooks-selftest.sh` |
| 2026-12-22 | user | requirement | 0 | Christmas week: 11 of 14 clinics were shut at opening; the risk was known and cut from the text to Tara | `sign-up-times-watch.yml` |
| 2026-12-22 | audit | silent | ? | A failed read showed as empty, and Save then wiped the private note | `scripts/check-quiet-errors.sh` |
| 2026-12-23 | audit | silent | 5 | The crash reporter crashed the app, and its one report sat unread | `production-watch.yml` |
| 2026-12-26 | user | silent | ? | Tara's phone counted only the next 12 clinics, so later sign-ups looked like none | `scripts/check-quiet-errors.sh` |
| 2026-12-27 | luck | silent | ? | The main folder was 155 commits behind, so merged fixes to our own hooks were not running | `.claude/hooks/session-start.sh` |
| 2026-12-27 | review | logic | 0 | Tara's yes to a full clinic did nothing on a slow signal, and said nothing | Its iPhone test |
| 2026-12-27 | review | logic | 0 | Two waiting migrations were written from old copies and would have undone parts of the juniors change | `scripts/check-migration-versions.sh` |
| 2026-12-27 | review | silent | ? | `stripe-charge` ignored a failed look at whether a clinic was canceled, and charged anyway | Its charge test |
| 2026-12-27 | review | logic | 0 | A yes to a child after the last class would have made a fee for nothing | Its probe |
| 2026-12-27 | review | tooling | ? | The copy check missed a sentence returned by a one-line function | `tests/extract-copy-selftest.sh` (2026-12-28) |
| 2026-12-27 | ci | tooling | 0 | The rule for Junior Elite changed, and the same branch's iPhone test still expected the old one; GitHub took 68 minutes to say so | `.claude/hooks/gate.sh` |
| 2026-12-27 | luck | silent | 1 | Tests on `main` were red after four merges in a row and nobody read GitHub's notice | `main-watch.yml` |
| 2026-12-27 | audit | tooling | 0 | Two checks built that morning could not catch the bugs they were built for, because their tests were written from the check and not from the bug | `tests/scripts-selftest.sh`, on the real old lines |
| 2026-12-27 | audit | time | 0 | From 12-29 our own push check would have refused every push over a date in a document | `tests/hooks-selftest.sh` |
| 2026-12-27 | team | claim | 4 | "Every quarter hour" and "every hour" watches really ran every 5.5 hours; Alex asked how it works and the times were looked up for the first time | Nothing yet |
| 2026-12-28 | audit | silent | ? | Tara's Players list asked the server once per child for its waiver, 128 requests at the club's size, on every search | `scripts/size-check.sh` |
| 2026-12-28 | luck | tooling | 5 | The status script could not read the list of live migrations and said "(could not read)" | Nothing yet: it reads the ledger itself now |
| 2026-12-28 | review | silent | 0 | A failed read of the children's waivers showed Tara nothing at all, as if there were nothing to say | `web/tests/faults-week.spec.mjs` |
| 2026-12-28 | review | logic | 0 | A database function copied from its December 3 version dropped a line added on the 26th | `tests/sql/junior_sessions.sql` |
| 2026-12-28 | audit | requirement | 40 | A parent was told only Tara can change a signed child's name or birthday, and Tara had no way to do it | `tests/sql/tara_fixes_a_child.sql`, `web/tests/faults-week.spec.mjs` |
| 2026-12-28 | audit | logic | 40 | A birthday in the year 17 was saved for a child (a year typed with two numbers on the website) | `tests/sql/tara_fixes_a_child.sql` |
| 2026-12-23 | audit | requirement | ? | The docs said Tara can change when sign-up closes; no screen could, and moving a clinic reset it | `web/tests/closes.spec.mjs` |
| 2026-12-31 | test | silent | ? | On a small laptop screen, a new length and then Save did nothing: a line appeared under the press and moved the button | `web/tests/closes.spec.mjs` (one press of Save) |
| 2026-12-23 | audit | silent | 99 | A notification that failed past its first tries was never sent again, and a comment said pg_net would (live since 2026-09-23) | `tests/sql/resend_failed_pushes.sql`, `tests/push/run.sh`, and `production-watch.yml` if the job stops |
