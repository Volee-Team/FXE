# 2026-12-09: Tara's answers on charges, member prices and the adult waiver (decision 0069)

Tara answered questions 174, 181, 191 and 192 by text to John.

- **174 and 181** needed no change: her tap already charges a session, and
  a member family's children already pay member prices with the parent
  playing or not. The question for 181 assumed a non-playing parent has no
  profile; since decision 0067 they have one with no rating. Both pinned in
  `tests/sql/tara_answers_1209.sql`.
- **191**: the adult waiver no longer comes before the app for a parent who
  does not play (app: `SessionStore.waiverWallDue`; members' site:
  `waiverWallDue`). Registering for a clinic themselves still asks.
  Verified on the simulator: a not-playing parent lands on Home unsigned,
  and Register opens the waiver, with no registration written. Four unit
  tests and a members' site test, each shown red. The site first carried a
  flag for "the server asked" that the app needs; its red run stayed green
  because the site opens the waiver directly on the refusal, so the flag
  was removed there.
- **Review** (independent, read-only): the wall had been the only thing
  asking for the adult waiver on a late request and on Accept. Both now ask
  on the server (`20261210000002`), shown red with the old functions; the
  members' site's Message Tara opens the waiver on that refusal like
  Register (it only showed a notice); the iPhone forgets an earlier ask at
  sign-out, so the next person on a shared phone is not walled; returning
  to the browser tab no longer replaces an open waiver. Each fix has a test
  that went red without it. Question 193 asks Tara whether her own Move In
  should stop for a missing waiver.
- **192**: already built in J8.
- Still open with her: 166 (the last winter class and days off) and 186
  (her words for the juniors notifications).
