---
name: feedback-read-failing-rows-not-probe-names
description: A probe that always fails locally can hide a new red row; compare whole red lines with scripts/probe-new-failures.sh, never probe names
metadata:
  type: feedback
---

Some probes always fail on the shared local database (stale seed, Playwright leftovers): calendar_feed, grants_are_explicit, pricing_and_revenue and two pro_role guard rows, listed in `scripts/probe-known-local-failures.txt`. Twice on 2026-12-11 a real new failure sat inside one of those probes (pro_role r4 flagging a new function), and John's Claude dismissed it as "the known ones" because it only read the probe name. CI caught it both times, at the cost of a 1.5-hour UI rerun.

**Why:** a known-failing probe still runs all its checks, and a new red row inside it looks identical at the summary level.

**How to apply:**
1. Save the probe run to a file and run `bash scripts/probe-new-failures.sh <saved run>`. It compares whole red lines, actual values included, so a new leak inside a row that was already red still shows.
2. Treat any line it names as yours until proven otherwise.
3. A new function whose body mentions `is_pro` or `'pro'` goes into pro_role r4's declared list in the same change.

Related: [[project-team-coordination]].
