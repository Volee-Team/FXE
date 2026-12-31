# 2026-12-28, afternoon: what went live, and two false alarms

**Live at 12:58 PM, pull request 252:** `20261228000008`, so Tara's Action Needed
lists junior fees she can charge and has not; words the app does not know no
longer empty a screen; her own cutoff everywhere. Read back on hosted: the
migration is in the ledger, a signed-out caller cannot run it, and both website
addresses serve main's file.

**The migrations of the day, in order:** 000005 and 000006 (one class, one fee),
000008 (fees not charged), then with pull request 255: 000010, 000011, 000012.
000007 and 000009 are not missing: 000007 was never used, and 000009 waits on
the branch for issue 251 and will get a later number.

**Two things looked broken and were not.** The status script called the watcher
of `main` late because it only counted runs started by a clock, and that watcher
starts after other runs (`scripts/live-status.sh`). GitHub's iPhone jobs on 255
"failed" in nine seconds: no Mac was free for 18 minutes and the job was
abandoned, so no test had run.

**Live at 5:37 PM, pull request 255:** 000010 to 000012, pushed 18 seconds after
the merge, so the check of `main` stayed green. Read back: all three in the
ledger, 351 signed-out calls refused. The two Yellow programs show "Ages 10+"
and still accept 8 and up, set on Tara's own screen. The first iPhone run on
GitHub failed when its Mac froze for 90 seconds; the same test passed 6 of 6 on
Alex's Mac, and the second run was green.
