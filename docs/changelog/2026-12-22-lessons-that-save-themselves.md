## 2026-12-22: lessons that save themselves, and a prompt log that had been dead

Alex: *"I don't wanna keep having to prod you to be like, are you remembering this."*

**What was broken, measured first.**

* The prompt log lost 116 of the 128 messages typed in this folder since
  2026-12-07 01:54 UTC. The 2026-12-06 change to `log-prompt.sh` skipped
  anything starting with `<system-reminder>`, and the desktop app puts one in
  front of most messages. All 116 started with one. The hook exited 0 each time. The
  log is what restores Alex's exact words after a compaction.
* The replay of Alex's last messages after a compaction printed nothing. It
  opened the last file by name in the log folder, and since early October that
  was `README.md`, then a handoff note. It now reads the chat's own transcript
  and says so when it finds nothing.
* The main checkout sat on a branch merged on 2026-12-10, 118 commits behind.
* A lesson written on 2026-12-11 (#202) was still an unmerged PR, conflicting
  on the one index line every lesson had to edit.
* #211 was built twice on 2026-12-13, once by each Claude.
* `gate.sh` refused pushes of other repos that have no hooks folder.

**What changed.**

* `scripts/lessons.py`: a correction is queued when typed, named every turn
  until closed, and that chat's `git push` is refused meanwhile. Shared lessons
  go out on their own branch and count before the PR merges. The list is built
  from the files, so nothing conflicts.
* Shared and personal apart: eight files of Alex's own preferences left
  `.claude/team-memory/` for his laptop. John's Claude no longer follows them.
* Session start says how far behind `main` the folder is, lists our own open
  PRs with their age and the issues someone has claimed, and after a
  compaction compares the prompt log with the transcript.
* `gate.sh` judges the folder a command runs in, ignores quoted text and
  heredocs, and blocks if it cannot run at all.
* `tests/hooks-selftest.sh` runs all of it in CI. The old logger and the old
  gate each fail it on the rows expected.
* An independent review on Fable found eleven faults in the first version,
  four of them blocking: odd-shaped pushes got past the new text stripping.
  `.claude/hooks/shell_text.py` now reads the command properly, and each
  finding is a test.

Two lessons recorded: evidence before assuming (replaces #202), and check at
the moment it matters (the Christmas-week sign-ups).
