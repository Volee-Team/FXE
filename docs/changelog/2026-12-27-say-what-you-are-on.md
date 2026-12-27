# 2026-12-27: each Claude says what it is working on before it starts

John: "We should have it like push to some doc before you start working saying
what ur working on". Most of it existed (open PRs and claimed issues printed at
session start, a warning on a file in the other person's PR). Three holes:

1. The overlap warning never fired in a worktree, where nearly all work happens:
   it kept the worktree folder in front of the path, so no path ever matched.
2. The list was read once, at the start of a chat that can live for days.
3. Nothing said when work was visible to nobody. PR #221's first commit was
   2026-11-16 and its PR 2026-12-21.

`overlap-check.sh` now reads the path inside the file's own checkout, reads
GitHub again every half hour, runs on `git commit` as well as on edits, and says
once per branch when no open PR and no open issue names it. A shared document
was the other way: both would edit the same file on every start, and it goes
stale the day someone forgets to clear it. An issue closes with its PR.

Eight of the new rows in `tests/hooks-selftest.sh` were red against the old hook.
