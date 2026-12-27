# What was made faster

Every row was measured before and after with the same command on the same machine.

| Date | Target | Before | After | Where measured |
|---|---|---|---|---|
| 2026-12-27 | `money_rows()`, every clinic (1481 rows) | 1177 ms (1162 to 1361) | 19 ms (19 to 23) | Hosted, read-only: both bodies as plain selects, 5 runs each, first dropped |
| 2026-12-27 | `money_rows(clinic)`, one clinic (Charge) | 1.1 ms | 0.8 ms | same |
| 2026-12-27 | `money_rows()` at 45,002 rows | 10.7 s | 0.33 s | Throwaway Postgres 14, the function itself |
| 2026-12-27 | Clean Debug build | 60 s (59 to 63) | 37 s (36 to 38) | Mac, 3 each, alternating |
| 2026-12-27 | Clean Release build | 110 s (108 to 113) | 93 s (91 to 96) | Mac, 3 each, alternating |

Old and new `money_rows` gave identical rows, both ways round, on hosted's 1481
and on the 45,002.

Not measured yet: starting the simulator while the app builds. It only matters
on GitHub's machines, where the first test waits on a phone nobody started.

Tried and left out: `-collect-test-diagnostics never` on the unit tests. It
saves nothing on most runs, and a red run would lose its evidence.
