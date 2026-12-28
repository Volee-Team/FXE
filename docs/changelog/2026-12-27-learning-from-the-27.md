# 2026-12-27: an alert for main, a bug log, and two checks that missed their own bugs

Alex: *"go ahead and do those 3 fixes"*, then *"what's every single possible
thing you can do to learn from your mistakes and be proactive in the future."*

- **`main-watch.yml`**: tests on `main` were red after four merges in a row.
  GitHub had said so each time, in a list that also holds every branch's
  failures. Now one issue, printed first in every chat, and `gate.sh` refuses a
  merge while it is open. A run that only lacked a Mac is started again.
- **`docs/bugs-that-got-through.md`**: who noticed each bug first, by month.
- **Two checks from this morning were wrong.** An independent review replayed
  the 27 bugs against them. `check-refusal-codes.sh` could not see a refusal
  raised by a trigger, and both of 2026-11-06's were. `check-quiet-errors.sh`
  did not know `.prefix(12)`, the exact line behind 2026-12-26. Both now fail on
  the real old lines, and the November commit replayed against app 1.0.1 is
  refused by the new check and passed by the old one.
- The better check found six reads on the web that drop their error
  (`web/play/play.js`, `web/index.html`). Each was read: all fall back safely
  (the cancel window falls back to 3 hours, which is today's setting), so they
  are listed as known.
- **`scripts/check-guesses.sh`**: a new question for Tara needs an example, and
  rules live on our own guess are listed in every new chat.
- `gate.sh` no longer refuses pushes over a passed date, which it would have
  from 2026-12-29.

**Rejected:** another written rule; an AI tapping through the live app (no
fixtures in hosted); a full mutation-testing tool. What is left is in the backlog.
