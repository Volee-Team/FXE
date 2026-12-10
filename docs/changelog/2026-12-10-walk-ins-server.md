# 2026-12-10: walk-ins, the server, Tara's laptop and the pros' app

Juniors phase 3, part 2. Tara's spec, section 05 ("Add Walk-In ... New
walk-ins go to Tara's Action Needed list as Payment follow-up needed ... Link
captured attendance to the eventual child profile without duplicating the
attendance or charge"), and question 194, answered "yes" by John: a known
child is a drop-in at the drop-in price; a new one waits for Tara's link.

- `20261210000005_junior_walkins.sql`: the table, `pro_add_walkin` (today's
  class; a known child becomes an approved drop-in at the session's drop-in
  price, a drop-in already asked for is approved, a signed-up child needs
  none), `pro_walkin_children`, Tara's `admin_junior_walkins`,
  `admin_link_walkin` and `admin_remove_walkin`, and `pro_junior_week` with a
  `walkin` row for a child not yet in the app.
- Tara's laptop: a "Walk-ins: payment follow-up needed" card on Action
  Needed, each with Link to child (her child search in the row) and Remove
  (second click).
- Tests: `tests/sql/junior_walkins.sql` (29 checks; red four times, one break
  each: the price, a second link, the pro's week, a signed-up child's drop-in)
  and a browser test on Action Needed (red with the Link call taken out).
  `grants_are_explicit` names the new internal helper.
- The sql-auditor (no critical or high): two pros adding one child at once
  now retry instead of raising; a pro cannot overrule Tara's decline for that
  date (question 195, default) or add a child outside the program's ages
  (decision 0065); a known child is deduplicated by the child, not the name.
  Probe rows k12b and k19 to k21; the probe is now 35 checks, red on each.
  Not race-tested by a script: the retry is ON CONFLICT DO NOTHING, which
  waits for the other transaction.
- The pros' app: Add Walk-In under today's juniors classes (`ProWalkInSheet`):
  a child in the app by name, or typed with the parent and a phone; the walk-in
  shows on the class as Walk-In with the parent's phone; Came / No-show stays
  on Session and Drop-In. `ProJuniorsTests` (10 of 10, red on the walk-in
  kind) and `ProFlowUITests.testProAddsAWalkIn`, run on the simulator against
  the local stack; its three screenshots were read back, and the sheet's
  title moved to the navy bar after the first run showed it white on white.
- A fresh code review of the batch (2026-12-10): picking a child from search
  now asks "Add {name}?" before it makes a drop-in the family is charged for;
  the note is capped at 280 characters; a long note, a long name and a retry
  have their own words; a double tap cannot add twice; a slow search cannot
  bring back an old list; Tara's Link says "That child is already on this
  class." when it is.
