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
2. **A program that does not: a date is approved when asked**
   (`decided_at` the moment it was asked, `decided_by` empty: the rule
   decided, not a person) when all three hold, and otherwise requested and
   sent to Tara as before:
   - the date has space (point 3);
   - the family could register for the session now, as `junior_sign_up`
     decides it: with sign-up open, a member family from the member opening
     and any other from the public one (a drop-in-only session has no
     window, so it never waits on one);
   - no other child of the same account already holds an approved drop-in
     on that class. Otherwise a parent could ask for one child after another
     and read the cap off the answers (hard rule 1).
   The condition is written closed: anything unknown is requested. A full
   date going to Tara is an assumption: Tara's sentence does not say what
   happens on a full day, and it is the behaviour she already has
   (question 208).
3. **Space on a date** is the session's cap, less the children signed up
   who have not said they can't attend that date, less the approved
   drop-ins that date, less the walk-ins on that date not yet linked to a
   child. A Can't Attend frees no place when that same child came anyway
   (a live walk-in linked to them). The first three are the numbers Tara's
   roster already puts
   against the cap (`admin_junior_session_days`); no other definition of a
   full date existed. A linked walk-in is already counted as its drop-in or
   sign-up. Requested dates still hold no place.
4. **Tara's alert names only the dates that wait for her.** A date approved
   at once sends her nothing (it is on her roster).
5. **The parent gets Tara's approval words for each date approved at
   once** (`dropin_approved`, `junior_dropin_approved_text`, exactly what
   her Approve sends): a record, and apps 1.1.0 to 1.1.2 still say "Tara
   will confirm each date." under every session. Not under the 24-hour cap,
   which limits what a parent puts on Tara's phone; this goes to the parent.
   Each date approved at once sends its own notice, so a parent who taps
   several dates at once gets several. Accepted: a drop-in is usually one
   or two dates, and each notice names its own day, as her Approve does.
6. **The last place, taken twice at once.** The space is counted under the
   session row's `FOR UPDATE` lock (was `FOR SHARE`), as `junior_sign_up`
   counts the cap, so a second parent's date waits for Tara.
   `admin_decide_dropin` takes the same lock before its update (session
   first, then the drop-in), so her Approve and a parent's date approved at
   once are counted one after the other. Capacity still never blocks her.
7. **Unchanged:** declined dates, a class already started, not a class date,
   a child already signed up, the waiver and the saved card; a second tap on
   a date already asked for changes nothing (a waiting date is not approved
   by tapping again); charging (`admin_charge_junior_dropin` asks only for
   an approved date, so one approved at once is charged the same way).
8. **The words (John, 2026-12-13).** A session whose program needs no
   approval shows **Drop In**, and "Tara will confirm each date." only while
   one of the child's dates there waits for her (a full day, or asked
   before the family's opening); "Drop-ins
   are only when there is space." stays. A program that needs approval keeps
   "Request Drop-In" and "Tara will confirm each date.". App and members'
   site alike.

9. **Accepted for now** (question 208 asks Tara):
   - After registration opens, a sign-up counts only sign-ups
     (`junior_sign_up`), not approved drop-ins, so a class can go over the
     cap on a date, as it can when Tara approves past it today.
   - Tara cannot take back a date approved at once; she still decides
     whether to charge it, and the parent can cancel it before class.

## Rejected

- **A second "full" function shared with Tara's roster.** The roster returns
  the parts and leaves the comparison to her; a new helper would be a schema
  object for one caller. The count sits in the one function that decides,
  next to the lock that makes it true.
- **Approving a waiting date when the parent taps it again and there is now
  space.** A second tap has changed nothing since 0063, and a date that
  waited for Tara is hers to answer.
- **Telling the parent nothing for a date approved at once** (the first
  version of this record). They see it on screen, but apps 1.1.0 to 1.1.2
  say "Tara will confirm each date." beside it and the notice is their only
  record; the reviews of 2026-12-13 asked for it.

## How we would know we were wrong

Tara finds a Red Dot class over its cap with drop-ins she never saw, or a
parent says a date said Approved and then was not. The first would mean the
space count misses someone on the class (a kind of attendee not in point 3);
the second, a race the lock does not cover.

Hosted, a Red Dot or Orange Dot date asked for before this shipped stays
requested until Tara answers it.
