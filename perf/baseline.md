# Baseline, 2026-12-26

Measured on `d3302ae` (the 1.1.3 pull request). Medians; the range in brackets.

| Target | Median | Range | Runs | How |
|---|---|---|---|---|
| iOS 26 UI tests (GitHub) | 64.0 min | 58.2 to 67.4 | 5 | `gh run view <id> --json jobs`, successful runs 2026-12-13 to 12-23 |
| iOS 27 UI tests (GitHub), after iOS 26 | 72.8 min | 72.1 to 72.9 | 4 | same |
| Build iOS app + unit tests (GitHub) | 27.0 min | 20.0 to 33.9 | 9 | same, `probes.yml` |
| Web admin browser tests (GitHub) | 7.1 min | 6.0 to 11.1 | 12 | same |
| SQL probes (GitHub) | 5.0 min | 4.5 to 6.4 | 12 | same |
| `money_rows()` on hosted, 1481 rows, warm | 1062 ms | 1057 to 1079 | 5 | `explain (analyze)` of its body through `scripts/hosted-read.sh`, first run dropped |
| Members' site, first page | 0.14 s | 0.11 to 0.25 | 5 | `curl`, warm |
| Admin page | 0.21 s | 0.18 to 0.32 | 5 | `curl`, warm |

Before any change: 591 unit tests pass (Mac, `d3302ae`); 60 of the browser
tests that need no database pass. The SQL probes and the UI tests need GitHub.

## Where the time goes

**Build iOS app + unit tests**, medians of 9 runs: Debug build 7.0 min, waiting
before the first test 7.5, the tests 3.3, after the last test 0.3 (up to 6.4),
Release build 7.8. `testTheCategoryIsRegisteredAtLaunch` alone takes 46 to
342 s there, waiting on a phone that has just started.

**iOS UI tests** (iOS 27, 2026-12-23): 47.3 min of UI tests, about 19 min of
building and starting them, 5.6 min of starting the phone and resetting the
database. iOS 27 starts only after iOS 26 ends: they share one test project.

**Database** since 2026-09-01 (`pg_stat_statements`): `admin_money_clinics`,
`admin_money_declined` and `admin_money_summary` took 9195 s in all; the next
query took 161 s. All three read `money_rows()`.
