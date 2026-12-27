# 2026-12-27: what our tests cannot see

Alex asked for a hard look at every test, check and hook, and at what keeps
going wrong. Four independent reviewers read the bugs that escaped since
October, the tests, the hooks, and current practice elsewhere.

**The answer.** The database and charge tests are strong. The gap was outside
the repository: production, the App Store version, Stripe, and what is really
deployed. In a sample of 27 bugs, no test written beforehand is known to have
caught one (a bug a test stops leaves no record, so that is a floor).

**Built, each seen failing first:**
- `production-watch.yml`: a crash, a stuck charge or lost notifications open an issue within the hour.
- `scripts/check-refusal-codes.sh`: the version in the App Store has words for every new refusal.
- `scripts/check-quiet-errors.sh`: no new line throws an error away; 97 old ones are listed and can only shrink.
- `scripts/check-functions-deployed.sh`: which live function is older than its code.
- `scripts/hosted-smoke.sh` proves Stripe can reach the live webhook.
- `gate.sh`: sees a merge or push inside an `if`, a loop, or after an option; compares a migration's content and not only its name; refuses `psql` at hosted, a function deployed from unmerged code and a reset of hosted; refuses an app or database push the iPhone tests have not passed here. The old gate fails 23 of the new cases.
- `scripts/check-migration-versions.sh`: a migration that rewrites a function must name the newest version of it. Two waiting on a branch were written from older copies and would have undone parts of the juniors change.
- The main folder moves itself to `main`'s newest commit at session start. It was 155 commits behind, so merged hook fixes were not running.

**Fixed:** `stripe-charge` ignored a failed look at whether a clinic was
canceled, and charged the card. The fee now waits.

**Checked and wrong in the reviews:** that live Stripe had seen one charge.
Hosted holds 1,033 successful live charges and 3 refunds.

**What went wrong the same day:** the rule for Junior Elite changed in one
branch and its iPhone test in another; GitHub took 68 minutes to say so. That
is the last `gate.sh` line above.

An independent review of these changes found one that would have blocked both
people: merging `main` after a local iPhone run asked for the run again. Fixed
before it merged, with a test.

Not done, and in the backlog: the released app's own tests against the newest
database, lock timeouts, a nightly run, and seven checkers with no test.
