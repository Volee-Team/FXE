---
name: questions-before-calling-it-done
description: "Six questions to ask before calling a change done (silent failure, stale copy, two suspects, race, the moment it matters, can the check fail), and turn each finding into a check"
metadata:
  type: feedback
---

Alex, 2026-12-27, on the checks that found real problems that day: "You should
be like thinking of those and new ones every single time", and anything that
goes wrong should be fixed and added to the rules each time.

Before calling a change done, ask each of these out loud:

1. **Silent failure.** If this breaks at 3 am, who finds out, and how? (A crash
   report sat unread for days; a charge sat at Processing for a day.)
2. **Stale copy.** What still holds the old rule: the app in the store, the
   website, a doc, another branch, a test? A rule change carries every test that
   pins the old rule in the SAME pull request. (#228 changed Junior Elite's rule
   in the database, the updated iPhone test sat in the app's branch, and GitHub
   took 68 minutes to say so.)
3. **Two suspects.** When a test fails, is it the code or the test's
   surroundings? Name both before fixing either. (All 48 iPhone tests failed
   because one simulator was stuck; the next failure was the Mac's language.)
4. **Race.** What if two people tap at the same instant? One update that names
   the state it expects; zero rows means someone was first.
5. **The moment it matters.** Is anything watching when it takes effect?
6. **Can the check fail?** Break the code on purpose and see it go red.

**Why:** each of these cost hours or reached Tara. Nearly all the bugs that
escaped since October were found by a person or an audit, not by a test.

**How to apply:** a finding becomes a test, a check or a hook in the same
session, never only a sentence here. Add a question to this list when a new
kind of miss shows up.
