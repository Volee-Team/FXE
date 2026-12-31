# 0074. Another club gets its own copy, set up from one folder (2026-12-30)

**Status:** accepted, John's. Revises the engineering sketch under Kat's
white-label ask in `docs/roadmap.md`, which preferred one shared app.
Pinned by `tests/apply-club.py`.

## What was asked

John, 2026-12-30: *"Setting this up for future clubs should be super easy and
simple like all that will change is the feature list, logos, colors, etc."* and
*"a checklist of all features and somewhere i can just upload their new images"*.
Shown both ways, he said to build it as a separate copy for each club.

## What we chose

Each club has its own app, website, database and Stripe account, all from this
code. There is one repo, not one per club: what differs is in `clubs/<club>/`, and
`scripts/apply-club.py <club> --to <folder>` makes that club's copy, ready to
build. The repo itself stays FXE, so a change is tested once. In order: the folder; an on/off switch per feature; the club's rules and
time zone as settings; then a setup page that writes the folder.

## Why

- One club's bug or data cannot reach another's.
- FXE's live database needs no `club_id` on every table, policy and function,
  a change to nearly every rule that hides things from players.

## What we gave up

- Every update goes out once per club. Fine for about ten clubs.
- Apple rejects template apps that the club does not submit itself (guideline
  4.2.6), so each club needs its own Apple developer account.

## How we would know we were wrong

More than about ten clubs, or a club that will not keep an Apple account. Then
the shared app with a club code is worth its cost. The folder is needed for that
too: its values become a row.
