# 2026-12-27: the Money lookup and the iPhone build check, faster

John: speed it up, and nothing may break, people are using it.

- **`money_rows`** (`20261229000001`) looked for a live fee once per row, and
  again each time a row's state was used. It finds them all once now. Same rows.
  The rule is written in it a second time, so `money_rows_same_rule` fails if it
  ever parts from `player_has_live_fee`.
- **Build iOS app + unit tests** starts the simulator before the build instead of
  after it, and builds for arm64 only. The Intel copy ran nowhere and shipped to
  nobody. The same 591 tests run.
- **The iPhone tests** wait less, and check the same things. 510 of their 2966
  seconds went on the "Save Password?" sheet, so `ci-ui-tests.sh` turns password
  saving off on its phone; 494 more went on Apple's wait, which takes a second to
  see what is already there. The phone starts while the app builds. GitHub has not
  timed it yet. `JuniorsFlowUITests` keeps Apple's wait: about 25 seconds, not
  worth touching it.
- **iOS 26 is off pull requests.** John asked why both versions run on every
  change. The five pull requests where both finished since 2026-12-12 passed on
  both, and the app treats 26 and 27 alike. Pull requests run iOS 27; `ios-26.yml`
  runs iOS 26 every night and on every version tag, and
  `scripts/check-ios26-tested.sh` must say YES before an App Store upload. What
  it costs: a bug only iOS 26 has can sit on `main` until that night. Nothing
  can stop a person uploading from Xcode, so the YES is a step in
  `docs/testflight.md`. To go back: `REQUIRED_IOS="27 26"` in
  `scripts/check-ui-test-record.sh` and the old job from this file's commit.

Numbers and commands: `perf/log.md`, `perf/baseline.md`.

**2026-12-30, brought up to date with `main`.** The first iOS 27 run on GitHub
failed four times over one mistake of mine: the test read the main button at
once, before the server had answered, while it still said Register, and left the
player signed up for the test after it. Apple's slower wait had hidden that.
Tests that need a button's words to change now wait for the words (`says`,
`FXETennisUITests/Waiting.swift`). The pro's audit test looks for the Save
Password sheet again before its second tap, which is what turned it red on
2026-12-28. iOS 26's own alert is gone: `main-watch.yml` came in with #237 and
does the same job.

**2026-12-31, the sign-up test.** `testNewUserCanSignUpAndReachAWorkingApp`
failed twice in one iOS 27 run (52913180290). The new, quicker wait tapped Not
Now while "Save Password?" was still opening. iOS 27.2 then hides the sheet but
leaves its window over the app, and every touch after that is lost. Repeated on
a Mac: tapped at once or after 0.3 s, stuck 4 of 4; after one second, 0 of 2.
The sheet was there because password saving stayed on for that phone, most
likely because iOS wrote its settings file after the script had looked for it.
Now the tests let the sheet finish opening and check that it went, and the
script waits up to a minute for the file, tries twice and says why when saving
is still on. Four new checks in `tests/scripts-selftest.sh`.

**2026-12-31, the same test on the iPhone SE.** The next iOS 26 run (52934754518)
failed twice at the waiver's agree box. That was the change above: it had also
swapped `agree.tap()`, which scrolls as far as it needs to, for `tapWhenReady`,
which stops after four short swipes, too few for the waiver on an SE. It is
`agree.tap()` again. One Manage tap was also lost and passed on its second try;
`openAdminClinic` now taps again if the clinic did not open (backlog).

**2026-12-31, too many sign-ins.** The run after that (52959277582) had 12 player
tests refused with "Too many attempts. Try again in a minute." Supabase's default
is 30 sign-ins and sign-ups in five minutes from one address, and the quicker
suite reaches it on the CI project. Hosted allows 300 (checklist D14), so members
are not affected. Every UI test now signs in through `SignIn.submit`, which waits
20 seconds and taps again, up to six times, only when the app shows exactly those
words. Checked on a Mac with a stand-in server that refuses the first two of every
three: the sign-up test got past both refusals twice; without the change it
stopped at the first, twice.

**2026-12-31, the build job's limit.** Run 52990026747 passed all 622 unit tests
and was then stopped at its 45-minute limit during the Release build: GitHub's Mac
took 30 minutes for the first build alone. The same job took 34 to 44 minutes in
the other runs that day. The limit is 75 minutes now; nothing it checks changed.

**2026-12-31, live.** #235 merged (`aa9b580`) with the iOS 27 and iOS 26 runs green,
and `20261229000001` went to hosted the same hour with `supabase db push`. All
1741 `money_rows()` rows were identical just before and just after (same md5),
grants unchanged; one run takes 31 ms on hosted, from about 1.2 s.
`supabase migration list --linked`, last two:

```
20261228000013 | 20261228000013 | 2026-12-28 00:00:13
20261229000001 | 20261229000001 | 2026-12-29 00:00:01
```
