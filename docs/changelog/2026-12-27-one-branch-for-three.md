# 2026-12-27: three waiting changes tested as one, and what the last review found

PR 227 (leftover grants), Tara's six answers of 2026-12-26 (decision 0072) and
app 1.1.4 (decision 0073 on phones) were three branches, each touching what the
iPhone tests cover. One after the other they would have cost GitHub about 140
minutes each, and no run would have tested what ships. They are one branch now,
in the order John gave: 227, Tara's, then his speed-up.

- **Her yes to a full clinic could be dropped.** On a slow signal the "Your
  clinic is full" question showed while the page was still reloading, and
  `perform` ignores a second action on a busy row, so her Add did nothing and
  said nothing. Found by the review of the combined branch, before it reached a
  phone. The question now waits for the reload
  (`testAYesToTheFullQuestionIsNeverDropped`).
- **A race test for a drop-in Tara answers while the parent cancels it**
  (`tests/sql/dropin_answer_race.sh`), asked for by the SQL review. With the row
  lock taken out she is told nothing about a spot she had filled, and the test
  goes red.
- **The copy check had two blind spots**: a sentence returned by a one-line
  function, and one that starts with a name. Two of decision 0073's sentences
  were outside the snapshot. 13 lines were added; every one was already in the
  app.
- The database tests for 227 alone and for all of it ran on two throwaway
  stacks of their own (another `project_id`, other ports), beside an iPhone run
  on the main one.
- **Decision 0073 is live** (PR #228 merged 19:26, `20261226000002` on hosted
  19:27): 26 children in before and after, no charge and no message sent by the
  update, every live web file the same as `main`. The laptop's fallback for the
  minutes before it is removed here.
