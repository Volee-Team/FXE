# 2026-12-10: Not now on the adult waiver

John, 2026-12-10 ("add not now"). The adult waiver stood before the whole app
(Alex, 2026-09-29: before you even see Home) with no way past it but signing
or signing out. Now it has **Not now**: the app opens unsigned until the next
launch or sign-out. Nothing about the rule moves: Register, a late request and
Accept still refuse an unsigned adult (`waiver_required`), and that refusal
opens the waiver again (`SessionStore.reopen`), even after Not now.

- `SessionStore.waiverDeferred` and `deferWaiver()`; the wall rule takes
  `deferred`; sign-out forgets it.
- Tests: `WaiverWallTests` (9 of 9; red with the rule ignoring Not now, on its
  three assertions) and `PlayerFlowUITests.testNewUserCanSignUpAndReachAWorkingApp`,
  which now taps Not now, lands on Home (screenshot read back), signs out and
  in, is asked again, and signs.
