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
alert names only the dates waiting for her. She charges an approved date
after class exactly as before. (The parent's notice: see the review fixes
below.)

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

## Review fixes (same day, second commit)

Two independent reviews came back "fix first"; John: "make assumptions for
everything". All in the same migration, `20261213000001`:

- **Before the family's opening a date waits for Tara**, as
  `junior_sign_up` decides the window (a member family from the member
  opening, any other from the public one; a drop-in-only session has no
  window).
- **No cap read off the answers.** A second child of the same account on a
  class the first already holds is requested.
- **The condition is closed**: approved only when the program needs no
  approval, the family could register, no sibling holds the class and the
  date has space; anything unknown is requested.
- **The parent gets Tara's approval words** (`dropin_approved`) for each date
  approved at once, a record and the answer for apps 1.1.0 to 1.1.2, which
  still say "Tara will confirm each date.". No cap on it: it is the
  parent's own.
- **Tara's Approve takes the session lock** before its update
  (`admin_decide_dropin`, re-created from `20261210000006` with marked
  lines), so her approval and a parent's date approved at once never both
  take the last place.
- **A Can't Attend frees no place** when the same child came anyway as a
  linked walk-in.
- **"Tara will confirm each date." comes back** under Drop In while one of
  the child's dates there waits for her (app and members' site).
- Accepted for now and asked as question 208: a class can go over the cap
  when sign-ups come after drop-ins were approved, and Tara cannot take
  back a date approved at once.

Tests, on the throwaway Postgres again: `junior_dropins_follow_approval.sql`
grew to 32 checks (a1 now expects the parent's notice; a5's C8; a7 the
second child; a8 the window; a9 a second tap after a place opens), each new
rule broken once and its rows red (no window: a8a, a8c and three
`junior_dropins` rows; no drop-in-only exception: a8d; membership ignored:
a8b; no sibling check: a7b, a7d; sibling check by session not date: a7e,
a3a, a3c; the walk-in clause gone: a5a, a5b; no parent notice: a1d, a1e;
the old open condition: a7b, a7d, a8a, a8c; a second tap that approves:
a9a, a9b). `junior_dropins.sql`: d3a approved (a member, her opening
passed), d3b requested (a non-member before the public opening), new d3d (a
member before the member opening, requested) and d3e (drop-in only,
approved), Tara's queue 3. `junior_review.sql` m2b adds a waiting date as
data, so Tara's add still cancels one (0/2). `junior_dropin_space_race.sh`
checks the answers as well as the rows, cleans up on any exit, and races
Tara's Approve against a parent (red with no session lock in
`admin_decide_dropin`: the parent approved too). `request_notify_race.sh`'s
header says what it still proves. The unit test reads the decoded session
and bookings through `dropinRows`, as the view does (red with a waiting date
ignored, and with an approved one counted as waiting); a new UI test
`testRedDotDropInIsApprovedAtOnce` on the fixture's Red Dot session (cap 93,
nobody on it) and the confirm line's identifier on the Junior Elite flow,
compiled, not run; a browser test for a full Red Dot day.

## After the re-audit (same day, third commit)

The re-audit said ship, with four small follow-ups, done:
`junior_dropin_space_race.sh` checks each answer in order (the first
approved, the second requested), starts the second only once the first is
seen holding its transaction, and checks the second waited (red under
`FOR SHARE`: both approved, the second waited 0s). `a2e` pins that a waiting
date sends the parent no approval words (red with a notice for every new
date). `junior_dropins.sql` d6h counts exactly one approval notice about Ava
for that Monday (red with Tara's Approve sending it twice, which the old
substring check let pass). Decision 0070 records that each date approved at
once sends its own notice.
