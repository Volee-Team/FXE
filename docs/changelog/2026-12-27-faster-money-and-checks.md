# 2026-12-27: the Money lookup and the iPhone build check, faster

John: speed it up, and nothing may break, people are using it.

- **`money_rows`** (`20261229000001`) looked for a live fee once per row, and
  again each time a row's state was used. It finds them all once now. Same rows.
  The rule is written in it a second time, so `money_rows_same_rule` fails if it
  ever parts from `player_has_live_fee`.
- **Build iOS app + unit tests** starts the simulator before the build instead of
  after it, and builds for arm64 only. The Intel copy ran nowhere and shipped to
  nobody. The same 591 tests run.

Numbers and commands: `perf/log.md`, `perf/baseline.md`.
