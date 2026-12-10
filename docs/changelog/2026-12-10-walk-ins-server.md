# 2026-12-10: walk-ins, the server and Tara's laptop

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
- Not yet: the pros' Add Walk-In in the app, next.
