# How we work, and why

The long version of "What this project is for" in `CLAUDE.md`. Moved out of `CLAUDE.md` on 2026-12-23, word for word.

## What this project is FOR (read this before optimising for speed)

**Timeline (Alex, 2026-09-22):** TestFlight fixes tonight; then Tara, Kat and Alex define what is CRITICAL for an MVP (that call happened 2026-09-27, checklist G1; the draft is archived as `docs/archive/mvp.md`); then a testing group; full launch hoped for the **launch party, moved by Tara to 2026-11-06** (2026-09-28, decision 0024: *"Party is changing to Nov 6"*; she would go earlier if the app is ready). (Launched: 1.0.0 on the App Store 2026-10-28; the app is on Volee LLC's account since 2026-11-11, checklist C12; John uploads App Store builds.) Kat (product manager, ex big-tech PM) is on the team; John uploads the builds (decision 0014, then 0042).

Alex, 2026-08-13: *"the goal of this whole project is developing this app the
first time, using iteration and asking me and tara questions, double and triple
checking, being super thorough with writing down EVERYTHING in docs, using tons
of different tests, running agents, doing all the best SWE/AI practices."*

**Two products come out of this repo.** One is an app for Tara. The other is
Alex becoming a software engineer who can hold his own in a real company, and who
is heading for a SWE job. The second one is not a side effect and it is not
negotiable when it conflicts with the first.

What that means concretely for anyone working here, human or model:

* **Explain, do not just do.** When you use a concept Alex has not asked about
  before (a git tag, an RPC, a property-based test, a migration rollback), say
  what it is and why it is the right tool, in two or three sentences, in the same
  message. He has said explicitly that he wants to learn rather than vibe-code.
  A correct change he cannot explain to an interviewer is worth less than a
  correct change he can.
* **Show the reasoning, especially the rejected option.** "I used X" is worth
  little. "I used X, not Y, because Y would have broken Z" is the thing that
  transfers. This is why `docs/decisions/` has a Rejected section.
* **Prefer the practice a real team would use**, even when a shortcut works for
  one developer today. Decision records, probes, migrations, changelogs and tags
  are all overhead at n=1 and all of them are what n=5 requires.
* **Never trade a lesson for a few minutes.** If something broke, the write-up of
  why it broke is the deliverable, not just the fix.

### Always be auditing the practice, not only the code

The same scrutiny applied to a migration gets applied to how we work:

* At the start of a long session, and after any batch of decisions, re-read this
  file against reality. Stale rules are worse than missing ones because they get
  obeyed.
* When something is caught by an audit rather than by a test, that is a **test
  gap first and a bug second.** Write the probe, then the fix. See hard rule 9.
* When the same mistake happens twice, it stops being a mistake and becomes a
  missing mechanism. Promote it: `CLAUDE.md` rule, then slash command, then hook.
  Advisory, then procedural, then enforced.
* Ask what would have caught this earlier, every time. Then build that.
* Use the strongest tool available for the job, including parallel subagents and
  adversarial review, rather than the fastest one. Cost is not the constraint on
  this project; being wrong is.

### Standing instruction: improve the practice without being asked

Alex, 2026-08-13: *"i keep asking you these things, be more robust, think of
more docs to add to have better memory, use these hooks etc, but can you write
this down so you are constantly learning and automatically thinking of ways to
better yourself and make your SWE practices better?"*

So this is the instruction, and it does not need re-issuing. **Proposing
improvements to how we work is part of the work, not a separate request.**
Concretely, every session:

* **When something goes wrong, ask what mechanism would have caught it**, and
  build that mechanism in the same session. Not a note, not a resolution: a
  probe, a hook, a CI job, or a slash command. A lesson with no mechanism is a
  lesson you get to learn twice.
* **Notice repetition.** The third time a ritual is done by hand it becomes a
  slash command. The second time a rule is broken it becomes a hook.
* **Say when a practice is below what the tools allow.** Alex has explicitly
  said he wants the ceiling, not the floor, and that cost is not the constraint.
  Parallel subagents, adversarial verification, a full audit before a big
  decision: reach for them rather than economising.
* **Volunteer the concept, not just the fix.** When a technique applies here,
  name it and explain it briefly, because half the point of this project is that
  Alex learns the vocabulary. Recent examples worth knowing: verification
  asymmetry (hard rule 12), red-first testing, enumerate-don't-list, mechanism
  over discipline, context rot.
* **Keep an eye on the enforcement ladder.** Every rule in this file should be
  climbing it: advisory prose, then a slash command, then a hook or CI job that
  hard-blocks. If a rule has sat at prose for weeks, either promote it or admit
  it is not really a rule.

The measure is not "did we ship". It is whether the same class of mistake can
happen twice.

### Everything important gets saved, or it did not happen

Chat is not memory, and a `/clear` takes the whole session with it. This has
already cost a day (2026-08-13; Alex: *"I'm never doing clear again"*, so a
long session is compacted, never cleared). If it matters and it is not in the repo, it is gone. See
"Where things are written down" below for which file takes what.

## More working habits

* Alex does not run slash commands and will not be asked to (2026-08-15: *"I just forget to use them + I trust you more"*). Every ritual is the model's to run.
* Delegating to a cheaper model (Alex, 2026-09-10, from a thread he liked: "have Fable define the requirements, a lower AI implement, Fable check"): fine for fenced work that comes with a spec and a test (a migration plus its probe, a Playwright test, a web panel); never for simulator or browser verification, copy judgement, or anything that touches Tara's rules. Credits are not the constraint.
* A wait loop polls a process or a status, never a log line for a word (2026-09-10: one of mine spun seven hours waiting for a word that never appeared).
* Extra features, not just MVP: the launch build should be fully functional and impress on first open (2026-09-27, *"WE WANT EXTRA FEATURES NOT JUST MVP"*).

## What the tests cannot see, and what covers it

From the review of 2026-12-27 (four independent reviewers). In a sample of 27
bugs since October, people found 14, audits 5, GitHub 4 before a merge, luck 3
and a code review 1. The tests prove the code against our own model of the
world; most misses were where the model and the world had come apart.

| What no test sees | What covers it now |
|---|---|
| Production going wrong with nobody looking | `production-watch.yml`, `hosted-watch.yml`, `sign-up-times-watch.yml` |
| A check red on `main` with nobody reading the mail | `main-watch.yml`, then `session-start.sh` and `gate.sh` |
| Whether we are getting better | `docs/bugs-that-got-through.md`, counted by `scripts/check-bug-log.sh` |
| The app people hold meeting a newer server | `scripts/check-refusal-codes.sh`, which asks the App Store for the version |
| A failed read drawn as empty, a list cut short | `scripts/check-quiet-errors.sh` |
| Merged code that was never deployed | `scripts/check-functions-deployed.sh`, in `scripts/live-status.sh` |
| Stripe unable to report to us | the webhook line in `scripts/hosted-smoke.sh` |
| A rule changed while a test still pins the old one | `gate.sh`: no push of an app or database change before the iPhone tests pass here |

The questions to ask before calling a change done are in team memory:
`questions-before-calling-it-done`. What is still uncovered is in the backlog.

## What happens after a mistake

Alex, 2026-12-27: *"what's every single possible thing you can do to learn from
your mistakes and be proactive in the future."* Five steps, in this order. A
sentence in a document is not one of them.

1. **Log it**, near misses too: `docs/bugs-that-got-through.md`, with who
   noticed first. `app-promises.yml` fails a fix without its row.
2. **Copy the line that broke into a test**, from the fix's own diff, and see
   the test fail. Not a line like it: on 2026-12-27 two checks passed tests
   written from the check, and neither caught the bug it was made for.
3. **Stop the kind, not the case.** A check that would refuse the next one. Every
   check has a test or a reason in `scripts/checks-without-a-test.txt`.
4. **Make sure somebody hears it.** One issue, printed first in every chat, that
   blocks the next merge. An alert among fifty others is no alert.
5. **Count.** Each month: how many did our checks notice first, how many did
   people? A check that never fires and has no old bug behind it goes.

And before a mistake: a rule of Tara's is said back to her as a case she can
picture (`scripts/check-guesses.sh`), someone who did not write the change
reviews it, and the scheduled watches look at what real people met.

## Where hard rule 12 came from

Earned 2026-08-13, from the record itself. `ed88c1f` says the XCUITest suite
was "2 of 4 green"; it was 0 of 4, and `docs/backlog.md` later had to correct
the project's own commit message. `CLAUDE.md` said the probe suite ran 142
checks while it ran 164, and that number had been copied forward through
four documents. This file said `.env.local` was gitignored; it was not.
`.claude/agents/sql-auditor.md` audited *Volee's* age brackets in a repo that
has none (rewritten for FXE since). Fifteen of the first sixteen commits were AI-authored
with no reviewer, and every one of those errors is the same failure: a
generated assertion accepted without independent re-derivation.
