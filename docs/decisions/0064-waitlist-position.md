# 0064. A player sees their own place on the Waitlist (2026-12-03)

## Decision

A player on a clinic's Waitlist sees their own place in it: "You're #2 on the
Waitlist". The place is 1 + the number of that clinic's Waitlist entries that
joined before theirs (by `registered_at`, then id), which is the order Tara
moves people in. `my_registrations.waitlist_position` (20261204000002), null
on every row that is not on the Waitlist. The members' site shows it on the
clinic page now; the app from 1.0.7.

## Why

A player to Tara, 2026-12-03: *"how far back am I on the waitlist for
tomorrow? I think that's the only thing that would make the better would be
telling us how far back on waitlist we are so that either we make other plans
or we know that there's a shot."* Tara: *"Good feedback agree."* John, the
same day: *"obv she moves people in order."*

## What stays hidden

Hard rule 1 hides the Player Pool's size. A place shows how many are ahead:
never who is on it, never the cap or the count in the clinic. The view stays
owner-run and own-rows-only; the probe asserts its columns exactly.

**What a place does reveal** (the sql-auditor, 2026-12-03): the newest
joiner's place minus one is everyone on the Waitlist, so whoever joins last
learns its length, and anyone could join and leave just to look. Any exact
place leaks this; a capped one ("#3 or later") leaks it only while the
Waitlist is short. The probe pins it (`newest_joiners_place_is_the_length`)
so no doc can claim otherwise. Whether Tara accepts it is question 188, and
the migration waits for her answer before it goes to hosted.

Someone Tara puts back on the Waitlist keeps the moment they first joined, so
they return ahead of later joiners and the places behind them go up by one.
That matches the order on her laptop, and it is what she wants: Tara,
2026-12-03, relayed by John: *"old spot"* (question 189). Pinned through her
own move, `place_player` (`put_back_keeps_old_place`).

## Rejected

- **Show the Waitlist's length** ("#2 of 7"): the size hard rule 1 hides, and
  Tara did not ask for it.
- **Show it in the app in 1.0.6**: it would have held 1.0.6 (the rating fix and
  juniors sessions) for another round of iPhone tests; 1.0.7.

## How we would know we were wrong

If Tara starts choosing from the Waitlist out of order (by level, by member),
a place becomes a promise she is not keeping; then this shows something else
or nothing. `tests/sql/waitlist_position.sql` pins the order rule.
