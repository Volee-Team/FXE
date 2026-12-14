# 2026-12-13: Drop-ins follow the program's approval

Tara, 2026-12-13: "The only players that need approval is junior elite and
elite. Not red dot." Decision 0070, narrowing 0063.

**What a parent sees.** On a Red Dot, Orange Dot or Recreational Yellow
session the button under the dates is **Drop In**, and "Tara will confirm
each date." is gone; "Drop-ins are only when there is space." stays. A date
with space comes back Approved at once. Elite and Junior Elite are as before:
"Request Drop-In", "Tara will confirm each date.", and every date waits for
her. App and members' site alike; the words are John's of 2026-12-13.

**What Tara sees.** A date approved at once sends her nothing; it is on her
roster with the rest. A full date still comes to her as a request, and her
alert names only the dates waiting for her. The parent gets no notice for a
date approved at once (they are looking at it). She charges an approved
date after class exactly as before.

**Space on a date** is the cap, less the children signed up who did not say
Can't Attend for that date, less the approved drop-ins on it, less the
walk-ins on it not yet linked to a child. Requested dates hold no place. Two
parents taking the last place at once: the session row is locked `FOR
UPDATE` (was `FOR SHARE`), so one is approved and the other waits for Tara.

Migration `20261213000001_dropins_follow_approval.sql`, the 20261211000004
body of `junior_request_dropins` with the changed lines marked `-- 0070`.

Tests:

- `junior_dropins_follow_approval.sql`, 20 checks, each rule broken once on
  a throwaway Postgres (never the shared local database): always asking
  (the old rule) turned 10 rows red; ignoring the program's switch, the four
  Junior Elite rows; each part of the space count turned its own date in
  `a5a_space_per_date` (and `a5b`, Tara's words); naming every new date in
  the alert, four rows; no decided_at, one.
- `junior_dropin_space_race.sh`: one approved, one requested, Tara told
  once. Red with the lock back to `FOR SHARE` (both approved, Tara told
  nothing).
- Probes that assumed every Red Dot or Orange Dot date waited for Tara now
  say why they don't: `junior_dropins` (five expected values now approved,
  Tara's queue 1, was 5), `junior_money` and `junior_review` (no
  `admin_decide_dropin` on a date approved when asked), `junior_walkins`
  (k4's date put back to asking, so it still tests a waiting date approved by
  a walk-in), and `pros_juniors_week`, `tara_request_notifications` and
  `request_notify_race.sh` (their program now needs approval, so they still
  test waiting dates). The whole suite on the throwaway database: the same
  four environment-only reds as `main` there (storage, default grants, a
  trigger called as a function, no API) and nothing else.
- `JuniorSessionsTests.testDropinButtonFollowsTheProgramsApproval`; red with
  the button always "Request Drop-In", and with the confirm line always shown.
- `juniors-play.spec.mjs`: Red Dot's Drop In with an open date Approved at
  once and nothing sent, Junior Elite's Request Drop-In and confirm line; the
  tests that needed a waiting date now use Junior Elite. Not run locally (it
  writes to the local stack); CI runs it.
- UI tests: `JuniorSessionsUITests`' drop-in flow, `AdminFlowUITests` K2 and
  `JuniorsFlowUITests`' Text Tara use Junior Elite, so their dates still
  wait for Tara. Compiled, not run.

`scripts/extract-copy.py` now reads button labels kept as constants
(`static let …Button = "…"`): moving "Request Drop-In" into
`JuniorSessionCopy` had hidden it from the copy gate, and "Drop In" would
never have been seen.

On hosted, a Red Dot or Orange Dot date asked for before this ships stays
requested until Tara answers it.
