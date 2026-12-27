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

Numbers and commands: `perf/log.md`, `perf/baseline.md`.
