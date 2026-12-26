# 2026-12-21: audit batch 1

Five finished fixes from the 2026-12-21 audit in one PR, so they share one
iOS UI run instead of queuing for one each (about 2h20m apiece on the single
`fxe-ci` database). Each keeps its own commits and its own entry:
`2026-12-21-device-token-one-account.md`, `2026-12-21-me-is-the-adult.md`,
`2026-12-21-web-double-click.md`, `2026-12-21-date-checks-warn.md`,
`2026-12-21-copy-gate-sees-more.md`.

New here:

- **Four error lines shortened** (John approved the words, 2026-12-21): the
  roster, clinics and notifications errors no longer say to pull to refresh,
  and the profile-save error no longer says to try again.
- **The Send recap test now tests the guard.** On the red-first run of the
  double-click fix, 5 of the 6 new tests failed on the old page and the Send
  one passed: the recap opens above Send and moves it, so the mouse's second
  click missed the button. The message Send was never exposed to a real
  double-click. The guard stays, and the test clicks the button itself twice.
- **From the fresh review of the batch.** Message everyone and Message the
  group have the same guard now: a click within 600 ms of the recap opening
  sends nothing. A Refund button left on screen by a failed reload works
  again. The daily doc-dates job compares overdue rows without their day
  counts, so it does not comment every day, and never says "Clear" when a
  checker failed.
