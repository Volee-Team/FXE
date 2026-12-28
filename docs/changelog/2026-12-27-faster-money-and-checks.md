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
  timed it yet. `JuniorsFlowUITests` keeps Apple's wait until #228 is in, because
  that pull request edits the same lines.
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
