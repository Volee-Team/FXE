# 2026-12-23: checks that do not need remembering

Alex asked whether the broken logger was "totally fixed", and whether the status
list could stop being wrong.

- **It was not totally fixed.** `bash -n` had been called enough. On a copy, one
  apostrophe inside the logger's quoted Python broke it and `bash -n` still
  passed. The Python is now in `.claude/hooks/hook_text.py`, so there is no
  quote to break, and the hook tests refuse a hook that has any. A message or
  reply that cannot be saved is said aloud in the next turn.
- **"Still open" is checked against GitHub** before a reply can end
  (`.claude/hooks/open_list_check.py`). It checks numbers of PRs and issues; a
  step with no number is still on whoever writes the list.
- **`scripts/live-status.sh` takes 3 seconds.** One line used to hang for over
  two minutes and come back unread. It also says when the folder is behind.
- **Sign-up times are watched without a laptop** (`sign-up-times-watch.yml`,
  `scripts/check-week-opens-together.sh`). Before asking the real question it
  must find the 2026-12-22 mistake in made-up weeks, or it fails.
- **`REVIEW.md` and `supabase/REVIEW.md`** give `/code-review` our rules. They
  count once they are on `main`.
- **`CLAUDE.md` went from 62 KB to 30 KB.** Detail moved word for word to
  `.claude/rules/` and `docs/practice.md`. Hard rule numbers did not change.
  Proven in this repo: reading `supabase/seed.sql` loaded the database rules.
- **A Supabase tool can no longer write a migration to hosted**: the gate
  refuses `apply_migration`. It used to watch shell commands only.
- The gate refused a harmless command because a file being written mentioned a
  reset. Fixed, with a test.
- Alex, on John's admin account in PR #221: "yes everyone should be admins".
