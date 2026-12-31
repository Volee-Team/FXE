**2026-12-31** — **The build check no longer starts a simulator while it builds.**
#235 started it early so the tests would not wait for it. The tests did get 12
minutes shorter, but the build beside it got 15 longer, and two runs hit their time
limit with every test green. Nobody had measured it: the pull request said so, and
it merged anyway. The numbers are in `perf/log.md`. The arm64-only build stays.

The rule that was missed: a change made for speed is timed where it will run before
it merges, not after.
