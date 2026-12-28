# What a review of this repo looks for

Read by `/code-review` from `main`. Rules come from `CLAUDE.md` (hard rules 1
to 14); name the rule in the finding. `supabase/REVIEW.md` adds the database's.

## Important means

Someone at the club would notice, or a member could see or do what they
should not:

- A player can see any of the nine hidden facts: clinic capacity, number
  registered, spots remaining, Waitlist size, other players' names, court
  assignments, other players' payment status, private coaching notes, clinic
  location. One exception: their own place on a Waitlist (rule 1).
- Anyone but Tara moves a player off the Waitlist, or an invitation expires by
  itself (rule 2).
- Tara is stopped by a full clinic. Capacity warns her and never blocks her.
- Money is charged, refunded or retried without her tap, or twice.
- A write that ignores what the row was: no `where status = ...`, or zero rows
  treated as success (rule 3).
- A row is deleted where it should be archived (rule 4).
- New words a member would read that are neither Tara's nor approved, or
  "Player Pool", "confirmed" or "registered" for a status (rule 13).
- An error swallowed so that a failed read looks like an empty list.

## Always check

- A new test: would it fail with the fix undone? A test that only repeats what
  the code does is a finding.
- The same change on the other surfaces: iOS app, members' site (`web/app`),
  Tara's laptop (`web/index.html`).
- A time shown or compared: New York, daylight saving, Sunday-start week.
- A script or hook that exits 0 on failure without saying so.

## Rounds

Read the pull request's "Done means" list first: check each line, then the diff.
A pull request gets at most four review rounds. From the second on, report only
what the last fixes broke or left. After the fourth, whatever is still not
Important goes to `docs/backlog.md`; if something Important is left, the plan was
wrong, so stop fixing and write down what to decide. (2026-12-26, after Cockroach
Labs, where a one-line fix took eleven rounds.)

## Leave out

Style, naming, formatting, missing comments, and anything CI already checks:
the copy list, doc paths and counts, migration immutability, secrets. At most
three small remarks. If it is clean, say so in one line.
