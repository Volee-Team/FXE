# 2026-12-30: one folder per club

John asked for the app to be easy to set up for another club. Step 1 of 4
(decision 0074, issue 262): the name, coach, contact, links, app id, colors,
logo and court photo now come from `clubs/fxe/`, through `scripts/apply-club.py`.

- Nothing changed for FXE: applying `clubs/fxe` to the old code changed no
  file, the 808 approved strings came out the same without touching the
  snapshot, and the four logo pictures are the same pixel for pixel.
- `scripts/extract-copy.py` reads `Club.coach` as the club's own word, so the
  copy gate still sees every sentence that names the coach.
- `tests/apply-club.py` sets up a made-up club and reads every word and string
  in it. It found "FROM TARA" in the app and on the members' site, which a
  search for "Tara" had missed.
- A fresh review found that moving the live key out of `web/config.js` made
  `scripts/hosted-smoke.sh` use the local key: every table read "closed" and
  nothing was checked. It now asks for a table that does not exist first, and
  stops unless the answer is 404 (`tests/smoke/pending.sh`).
- Built for real: the made-up club's app ran on a simulator beside FXE's, with
  its own icon, name and colors.

**The run that met midnight.** This branch's iOS 27 run had no failures and
was still red: it reset the test database at 22:47 New York and reached the
pro's tests at 00:00, where two skip because their clinic is dated the day
before, and a skip is not a pass. `scripts/ci-ui-tests.sh` already waited out
midnight, from 23:00; a run takes up to 74 minutes, so it now waits from 22:30.
