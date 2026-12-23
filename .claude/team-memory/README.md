# Team memory: lessons both Claudes work from

One lesson per file: what happened, why it matters, how to apply it. Every
session prints the list at its start, built from the files themselves
(`scripts/lessons.py index`), so there is no index to edit or to conflict on.
It reads `origin/main` and every pushed `lesson/*` branch, so a lesson counts
for both Claudes as soon as it is pushed, before its PR merges.

**What goes here:** how this project is built, tested and run, and how Tara's
program works. **What does not:** how one person likes Claude to talk or work.
That goes in `~/.claude/rules/how-i-work.md` on that person's own laptop. Until
2026-12-22 eight files here were Alex's own preferences (his texting style, no
em-dashes in chat, never `/clear`), and John's Claude was following them.

**Adding one:** `python3 scripts/lessons.py shared <slug> "<one line>" --body FILE`.
The repo is public: no passwords, keys, phone numbers, email addresses or
members' names. `python3 scripts/lessons.py check` refuses the obvious ones and
CI runs it; it cannot recognise a member's name, so read for those.
