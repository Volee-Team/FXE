# 0071. Elite drop-ins open week by week: members Thursday 8 AM, everyone else Friday noon (2026-12-26)

**Status:** accepted; the rule is Tara's, relayed by John. Replaces decision
0063 §5 ("Elite by the day is a clinic") as the way to run Elite, and narrows
her "Drop ins anytime" (0063, question 176) for the sessions she switches on.
Built in `supabase/migrations/20261226000001_dropins_open_by_week.sql`. Pinned
by `tests/sql/junior_dropins_by_week.sql`, `faults-juniors.spec.mjs`,
`play-stubbed.spec.mjs` and `JuniorSessionsTests`.

## What Tara said (2026-12-26)

> Elite juniors needs to be changed (sorry) elite will be a hybrid of adult and
> junior. So.. they can sign up for the session or members get first dibs
> Thursday 8am - Friday noon for the following week to drop in to elite. At
> noon Friday, nonmembers can drop in for the following week.

Of every other group, on 2026-12-01: "Drop ins anytime". That stays.

## Decision

1. **A switch on the session** (`junior_sessions.dropins_by_week`, off by
   default), not a rule about a program's name. Tara turns it on for Elite; if
   she wants it for Junior Elite too, it is the same tick (question 220).
2. **With it on, a class date opens to a family when an adult clinic on that
   date would**: members Thursday 8:00 AM, everyone else Friday noon, before
   the Sunday to Saturday week holding the class, New York time
   (`member_opens_at`, `public_opens_at`). Once open, a date stays open until
   its class starts. The family is a member as `family_is_member` says (0063 §6).
3. **The server refuses a date not open yet** (`dropin_not_open_yet`), and the
   whole request with it: all dates or none, as before.
4. **A parent is sent only the open dates** (`junior_sessions_for_child`), so
   the apps already on phones and the members' site offer the right ones with no
   release. The session still shows with its first and last class, its prices
   and Register for Session. A child signed up for the session keeps every date:
   Can't Attend picks from them.
5. **Tara's yes is unchanged** (0070): each Elite date still waits for her
   (question 219). Whole-session sign-up keeps its own two opening times.
6. **The setting saves with the rest of the session**:
   `admin_save_junior_session` gains one last argument with a default, and the
   old version is dropped in the same migration. A call without it leaves the
   switch alone, so a laptop page opened before this cannot turn it off.
7. **No new words for parents.** The refusal reads "That just changed. Here's
   the latest.", the sentence the shipped apps and the site already show for it
   (they look for `dropin_not_open`, which the new name contains). It is rare:
   closed dates are not offered.

Assumed until Tara answers: Elite is for children only (218), she approves each
date (219), Junior Elite stays any time (220).

## Rejected

- **Elite as clinics, one per day (0063 §5).** She wants the whole session and
  the drop-ins in one place; a clinic has no whole-session sign-up. Elite days
  already made that way keep working.
- **A second small function for the switch.** Two calls behind one Save: the
  second can fail and leave a session that looks saved with its drop-ins open
  any time.
- **The new save beside the old one.** A call with the old arguments would match
  both, and the server refuses a call it cannot tell apart.
- **Hiding the dates in the apps.** It would wait for a release, and a parent
  asking the server directly would still get in.

## Known limit

A page or app left open across Thursday 8 AM or Friday noon shows the new dates
the next time it reads, not on the second. Coming back to it is enough on the
members' site and from app 1.1.3; in 1.1.2 a parent pulls down or opens the
child's page again.

With whole-session sign-up off and no date open yet, the card says "Drop-in
only" with a price and no reason. The line that would say when dates open is
Tara's to word (question 221).

Superseded 2026-12-26 by decision 0072, point 11: she worded it, and the card
shows it.

## How we would know we were wrong

A parent says an Elite date was missing after noon on a Friday, or Tara gets an
Elite request for a week that had not opened.

## Undo

Fastest, no migration: Tara unticks the box on the session. Dates already asked
for stay.

To take it all out, a new migration (never an edit to `20261226000001`):
`junior_request_dropins` as in `20261213000001`, `junior_sessions_for_child` as
in `20261207000002`; drop `admin_save_junior_session` (16 arguments) and
`admin_junior_sessions()`, then create both as in `20261203000002` with their
revokes and grants; drop `junior_dropin_opens_at(uuid, date, boolean)`. The
column can stay. Take the checkbox off the laptop page first: with it ticked, a
save would name an argument the server no longer has. No other data changes.
