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

Undone 2026-12-31: starting the simulator while the app builds, in "Build iOS
app + unit tests". It went in unmeasured, and on GitHub's Macs the two fight for
the same machine. Medians in minutes from the job's own step times, 22 green runs
without it and 7 with:

| Step | Without | With |
|---|---|---|
| Build (Debug) | 7 | 22 |
| Unit tests | 15 | 3 |
| Build (Release) | 7 | 10 |
| Whole job | 31 | 36 |

Two more runs with it were stopped by the time limit: 45 minutes on 2026-12-31
(run 52990026747), then 75 the same day, 68 of them in the Debug build (run
53018610679). Every test had passed in both.

Tried and left out: `-collect-test-diagnostics never` on the unit tests. It
saves nothing on most runs, and a red run would lose its evidence.

## The iPhone tests (2026-12-27, timed on GitHub 2026-12-30)

| Target | Before (46 tests) | After (48 tests) | Runs |
|---|---|---|---|
| iOS 27 | about 72 min | 60 min | one, 52861466932 |
| iOS 26 | about 66 min | 54 min | one, 52861467099 |
| What a pull request waits for | about 138 min, 26 then 27 | 60 min, 27 only | |

Five checks that something is *not* on screen then got 3 to 5 seconds each to
look, because the faster sign-in let them look too early: about 18 s more.

From the step times in the iOS 26 recording of run
52157721114 (46 tests, 2966 s of steps):

| Where the time went | Seconds | Change |
|---|---|---|
| Looking for and closing "Save Password?" | 510 | Password saving is off on the test phone, so it never comes up |
| Apple's wait looks after a second even when the thing is there | 494 | `appears(within:)` looks at once (578 s over every file, 494 in the four changed) |

So about 17 of those 49 minutes, per iOS version, is the most these two can
save. That is a sum from a recording, not a measured result. The phone also starts during
the build now, and the build is arm64 only (60 s to 37 s on a Mac).

Checked here, on iOS 26.0 and 27.0: the new wait answers the same as Apple's
(there: 0.01 s against 1.05 s; not there: both the full time). On iOS 27 the
sheet came up on 4 of 4 sign-ins before the setting and 0 of 4 after. On iOS 26
it did not come up here even before, so only GitHub can show that one.

Tried and left out: writing the setting before the phone's first start. iOS
overwrites it, and one iOS 26 phone hung.
