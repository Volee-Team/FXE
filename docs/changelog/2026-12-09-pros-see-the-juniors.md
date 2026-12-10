# 2026-12-09: Pros see the juniors (decision 0068)

Juniors phase 3, part 1, for the first class the week of 2027-01-04.

- **Server** (`20261210000001_pros_juniors_week.sql`): `pro_junior_week()`
  lists each session class today to six days out, every child with age,
  Session or Drop-In, Can't Attend, and the parent's name and phone, with
  Requested and Canceled drop-ins apart and declined dates left out.
  `pro_set_junior_no_show()` marks Came / No-show on today's class once it
  has started: a session child in the new `junior_session_no_shows` (no
  client grant), a drop-in in `junior_dropins.no_show`; a charged drop-in is
  `clinic_locked`. Pros see no money.
- **iPhone**: the pro's Manage tab shows each class under its day, with Text
  and Call for the parent and the Came / No-show toggle on today's.
  `ProJuniors.swift`, 8 unit tests.
- **Probe** `pros_juniors_week`. The first run of the week rule stayed green with an eighth day added:
  the harness passes any actual that contains a lettered expected, so extra
  rows after the expected text passed. An exact row count now pins it.
  `pro_role` r4 caught the two new functions missing from its list of
  functions allowed to ask `is_pro()`, as it is meant to.
- **Verified** on the simulator as the seeded pro: the class, both
  children, both marks, and the undo, each read back from the database.
- **Review** (sql-auditor, read-only): one high finding fixed. The first
  draft locked only a charged drop-in, so a pro could try each child and
  learn which families Tara had charged; now one charge locks the whole
  class alike. Also fixed: setting Came back deleted the row (hard rule 4),
  refusals named which kind of row an id was, a canceled drop-in showed
  beside the same child's live one, and the session was not locked before
  the mark. The probe grew to 39 checks covering drafts, canceled sessions
  and sign-ups, days off and the column list; two of the new refusal
  checks were green under their break at first, because `not_today` from
  the date check answered first, and got cases that pass the date check.
  `junior_grants` and `grants_are_explicit` now list the new table and
  functions, each shown red with a leaked grant.
- **Split off**: Elite-day children for pros (J10), because five guards
  hide them and must move together; Tara seeing session no-shows (J11).
