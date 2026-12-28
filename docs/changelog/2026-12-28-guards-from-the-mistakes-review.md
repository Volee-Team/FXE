# 2026-12-28: guards built from every past mistake

Six readers went through the prompt logs, 173 diaries, the bug log and 677
transcripts and sorted what went wrong since August into eleven patterns. The
costliest: a status said from memory, 17 times. The worst of those was push,
dead for weeks and through launch while the list said it was done or someone
else's.

Built here:

- `.claude/hooks/open_list_check.py`: a "Still open" list of two or more lines
  goes back once unless `scripts/live-status.sh` ran since the person's last
  message. The hook existed since 2026-12-23 and only checked pull request
  numbers; it had never fired.
- `scripts/live-status.sh` prints how long ago each GitHub watch last ran, LATE
  past its limit (`scripts/watch_age.py`). "Every 15 minutes" was really every
  5.5 hours and nobody could see it.
- The session start says when this machine's Claude Code is too old for the
  guards. An old version ignores a newer hook without a word.
- A refused push now prints which path is missing; the gate looked for the word
  FAIL and `check-doc-paths.sh` says MISSING.

The first draft of the first one was blind: the app marks typed messages with
an origin, and the draft took any origin for a robot. Found by counting the
marks in a real transcript before trusting the tests.

Not built, on purpose: another date rule (they froze the repo five times), and
removing the gate's uncommitted-files rule (9 blocks, no catch), which loosens a
guard and is Alex's and John's call.
