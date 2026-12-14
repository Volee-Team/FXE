# 0070. Drop-ins follow the program's approval: only Elite and Junior Elite wait for Tara (2026-12-13)

**Status:** accepted; the rule is Tara's, the words John's (2026-12-13).
Supersedes the part of decision 0063 that says each drop-in date needs her
approval, for programs that do not need approval. Built in
`supabase/migrations/20261213000001_dropins_follow_approval.sql`. Pinned by
`tests/sql/junior_dropins_follow_approval.sql`,
`tests/sql/junior_dropin_space_race.sh`, `JuniorSessionsTests`
(`testDropinButtonFollowsTheProgramsApproval`) and `juniors-play.spec.mjs`.

## What Tara said (2026-12-13)

> The only players that need approval is junior elite and elite. Not red dot.

Each program already carries that switch: `junior_programs.needs_approval`,
true for Elite and Junior Elite, false for Red Dot, Orange Dot and
Recreational Yellow. Until now it decided a whole-session sign-up only; every
drop-in date waited for her (0063: "Each date needs Tara's approval, even for
an approved Elite child").

## Decision

1. **A program that needs approval: unchanged.** Every drop-in date is
   requested and goes to Tara, even for a child she approved for the program.
2. **A program that does not: a date with space is approved when asked**
   (`decided_at` the moment it was asked, `decided_by` empty: the rule
   decided, not a person). A full date is requested and goes to Tara as
   before. This part is an assumption: Tara's sentence does not say what
   happens on a full day, and a full day coming to her is the behaviour
   she already has.
3. **Space on a date** is the session's cap, less the children signed up
   who have not said they can't attend that date, less the approved
   drop-ins that date, less the walk-ins on that date not yet linked to a
   child. The first three are the numbers Tara's roster already puts
   against the cap (`admin_junior_session_days`); no other definition of a
   full date existed. A linked walk-in is already counted as its drop-in or
   sign-up. Requested dates still hold no place.
4. **Tara's alert names only the dates that wait for her.** A date approved
   at once sends her nothing (it is on her roster).
5. **The parent is sent nothing for a date approved at once.** They tapped
   it and see Approved on screen; the notice an approval sends
   (`admin_decide_dropin`) is for Tara's approval.
6. **Two parents and the last place.** The space is counted under the
   session row's `FOR UPDATE` lock (was `FOR SHARE`), as `junior_sign_up`
   counts the cap, so the second parent's date waits for Tara.
7. **Unchanged:** declined dates, a class already started, not a class date,
   a child already signed up, the waiver and the saved card; a second tap on
   a date already asked for changes nothing (a waiting date is not approved
   by tapping again); charging (`admin_charge_junior_dropin` asks only for
   an approved date, so one approved at once is charged the same way).
8. **The words (John, 2026-12-13).** A session whose program needs no
   approval shows **Drop In** and not "Tara will confirm each date."; "Drop-ins
   are only when there is space." stays. A program that needs approval keeps
   "Request Drop-In" and "Tara will confirm each date.". App and members'
   site alike.

## Rejected

- **A second "full" function shared with Tara's roster.** The roster returns
  the parts and leaves the comparison to her; a new helper would be a schema
  object for one caller. The count sits in the one function that decides,
  next to the lock that makes it true.
- **Approving a waiting date when the parent taps it again and there is now
  space.** A second tap has changed nothing since 0063, and a date that
  waited for Tara is hers to answer.
- **Telling the parent with the approval's words.** They are looking at the
  answer; a push saying the same thing a second later is noise.

## How we would know we were wrong

Tara finds a Red Dot class over its cap with drop-ins she never saw, or a
parent says a date said Approved and then was not. The first would mean the
space count misses someone on the class (a kind of attendee not in point 3);
the second, a race the lock does not cover.

Hosted, a Red Dot or Orange Dot date asked for before this shipped stays
requested until Tara answers it.
