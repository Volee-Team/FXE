# 2026-11-30

**2026-11-30** — **CI's UI runs wait out midnight.** The seed's pro clinic is dated the New York day of the reset, so the iOS 18 half of #162 (reset 23:57, tests after midnight) found the pro's Today empty and four pro tests failed. `scripts/ci-ui-tests.sh` now waits, from 23:00 New York, until just after midnight before a reset; `ios-ui-tests` gets 210 minutes for that hour. John chose this over moving the clinic into the tests.
