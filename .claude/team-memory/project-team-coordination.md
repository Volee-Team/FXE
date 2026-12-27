---
name: project-team-coordination
description: How Alex's and John's Claudes avoid colliding: the open-PR listing, the overlap warning, the push guard, the diary folder
metadata:
  type: project
---

Alex and John each run their own Claude Code on this repo. Since 2026-12-05:

- The session start prints the other person's open PRs with the files they touch (cached in `.claude/.cache/`, gitignored).
- `.claude/hooks/overlap-check.sh` runs after every edit and every `git commit`. It warns once per file when you change a file in the other person's open PR (the edit stands; keep it small and never renumber shared lists), and once per branch when nobody else can see the work: no open PR and no open issue names the branch. Say it then: `gh issue create --assignee @me --title "Working on: ..." --body "Branch: ..."`, or a draft PR. It reads GitHub again every half hour.
- `.claude/hooks/gate.sh` refuses `supabase db push` while any local migration is missing from `origin/main`. Override: `FXE_PUSH_BEFORE_MERGE=1` in the command, then merge that PR the same day.
- The diary is `docs/changelog/YYYY-MM-DD-slug.md`, one file per session. After merging an older branch that added an entry to CLAUDE.md, run `scripts/split-changelog.py`.

**Why:** three collisions in a week: questions 145 and 146 numbered twice (2026-11-27), migrations on hosted from unmerged branches (11-20, 11-25, 11-30), and every branch conflicting in CLAUDE.md's changelog, which was also 158 KB loaded into every session.

Added 2026-12-27, when John asked for a place to say what you are working on before starting: the overlap warning had never fired in a worktree, and one branch had been unseen from 2026-11-16 to 12-21.

**How to apply:** read the teammate list at session start; take the next free question or decision number from `origin/main` right before committing; push migrations from `main` after the merge.
