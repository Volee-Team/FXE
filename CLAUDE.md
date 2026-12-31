# FXE Tennis - Project Context

iOS native app (Swift / SwiftUI). Backend is Supabase (Postgres + Auth + Edge Functions; APNs push through the `push` edge function, decision 0008). Clinic registration and roster management for the FXE tennis program.

**This is NOT Volee.** Separate repo, separate Supabase project, separate bundle ID, separate App Store listing. They share patterns and a developer, nothing else.

---

## What this app is

The digital front door for the FXE tennis program. It replaces repetitive texts, spreadsheets, manual clinic lists, and scattered reminders with one system for registration, player management, clinic communication, payment checkboxes, and court organisation.

**The product rule that settles most arguments:** the app organizes information. Tara makes all coaching, player-selection, clinic-balance, and court-placement decisions. When unsure whether to automate a decision or leave it to Tara, leave it to Tara.

Source spec: the FXE Tennis Version 1 Developer Guide. Engineering decisions derived from it: `docs/archive/engineering-design.md`. Questions for Tara, each marked with the decision that answered it: `docs/questions-for-tara.md` (the August version she was first sent is `docs/archive/for-tara.md`; the 2026-09-12 short list is `docs/archive/for-tara-2026-09-12.md`). These four lived in a folder beside the repo until 2026-09-12, when Alex moved them in: a doc outside the repo is a doc nobody can find or version.

---

## Who is who, and what matters to them

**Tara** — FXE tennis pro. She is the client, the administrator (John has an
admin login too), and the only person whose opinion settles a product argument. She currently runs the
program from texts, a spreadsheet, and a handwritten court sheet. She is not
technical and should never be asked a technical question; translate first.

**Alex** — building it. Relays Tara, makes engineering calls, does not want to
be asked the same thing twice.

**Kat** — product manager, joined 2026. Asks the questions a real company asks:
architecture diagrams, data docs, how changes get approved, where bugs live.

**Wayne** — joined the 2026-10-19 call with Tara, Kat and John; an ex data
engineer helping the team.

**FXE** is a member club. That is not decoration: it is why clinic location is
hidden from players. Tara, 2026-08-02: *"I don't want it to look like it is for
everyone and all nonmembers by listing where FXE is at."*

---

## Build & Run

```bash
supabase start               # local Postgres, Auth, Storage; Docker must be running
supabase db reset            # every migration plus seed; destroys LOCAL data
bash tests/run-probes.sh     # the database tests; prints its own totals
export SUPABASE_DB_PASSWORD='<from .env.local>' && supabase db push   # hosted
supabase migration list --linked   # after a push: paste it into the session's docs/changelog/ file
docker exec -i supabase_db_FXE-Tennis psql -U postgres -d postgres -f - < tests/sql/pricing_and_revenue.sql   # one probe
```

| | |
|---|---|
| Hosted project | `amnaxvznkadkgzdxzegw` (`fxe-tennis`, us-east-1) |
| Remote | `github.com/Volee-Team/FXE`, branch `main`, public |
| CI | `.github/workflows/probes.yml`, on every push and PR |

`.env.local`, on a machine that needs one, sits at the repo root and is gitignored. A claim in a doc is not a
control: if a doc says something is protected, check the mechanism exists.

**Hosted is written by `supabase db push` and by nothing else**, from `main`,
after the probe suite passes locally. `apply_migration` is never used:
on hosted it stamps its own version and splits the ledger (2026-08-13). If
`db push` cannot run, get the credential.

**No test fixtures in hosted, ever.** Nothing from `supabase/seed.sql`, nothing
a probe creates: probes delete rows and point only at a throwaway Postgres.
Tara's real clinics and accounts go in through the screens a person would use.
Where no screen exists, that is a feature to build, not a reason for an INSERT.

---

## Testing & verification protocol

**A clean build is not proof a feature works.** Before claiming any task is done, produce an artifact.

* **SQL / RPC changes** - run the probe suite (`bash tests/run-probes.sh`) and paste the result table. Add a new probe for any invariant worth protecting permanently.
* **Swift logic** - XCTest in `FXETennisTests/`.
* **UI flow changes** - build, install on the booted simulator, screenshot each step, and read the PNGs back.
* **Permission changes** - re-run `tests/sql/information_hiding.sql`. It is the safety-critical probe.
* **Concurrency changes** - re-run `tests/sql/capacity_race.sh`.

A push that changes the app or the database is refused until the iPhone tests
have passed on it on this Mac (`gate.sh`; `FXE_UI_UNTESTED=1` for an early
draft). What the tests cannot see, and what watches it: `docs/practice.md`.

Never say "this should work." Either you verified it and can show the artifact, or you say plainly that you have not verified it yet.

A probe is written from the rule, never from the code, and is seen failing once
before it counts: `.claude/rules/probes.md`.

---

## Hard rules

1. **Information hiding is a database concern, never a UI concern.** Nine things are hidden from players: clinic capacity, number registered, spots remaining, Player Pool size, other players' names, court assignments, other players' payment status, private coaching notes, and clinic location. Hiding these in SwiftUI hides nothing. They are enforced by revoked table grants plus narrow views (`clinics_public`, `my_registrations`, `my_clinic_messages`, `my_news`, `my_past_clinics`). **Never grant a client direct SELECT on `clinics`, `registrations`, `player_notes`, or `clinic_templates`. Never return a count of anything to a player.** One exception, Tara's: a player's own place on a Waitlist ("You're #2 on the Waitlist", decision 0064), which shows how many are ahead; the newest joiner's place is the Waitlist's length, and she accepted that (question 188, 2026-12-03). Pinned by `tests/sql/information_hiding.sql`.

2. **Nothing is ever auto-promoted.** Tara picks every Waitlist move by hand. The app never invites the next player automatically and never auto-expires an invitation. Before clinic day her tap (Move In) is the confirmation and the player is told they're in; on clinic day it is an invitation and nobody is confirmed without their acceptance (decision 0047, 2026-11-04).

3. **Every state transition is conditional.** Use `UPDATE ... WHERE status = 'expected' RETURNING *` and treat zero rows as "someone got there first," surfaced as a friendly message. Never an unconditional status write: Tara cancelling an invitation while the player accepts is a real race.

4. **Archive, never delete.** Players deactivate (`is_active`), clinics and registrations cancel, templates and news archive. Canceled registrations stay visible to Tara with their timestamp.

5. **Age is derived, never stored.** Children store `date_of_birth`. Use `player_age(dob)`. A stored age is silently wrong within a year. (Volee learned this with a deprecated `age_group` column.)

6. **Never revert or remove existing functionality without asking.** If something looks unused, it may be load-bearing for someone's in-flight work. Ask.

7. **Templates snapshot, never reference.** `create_clinic_from_template` copies values in. Editing a template must never rewrite already-published clinics.

8. **A privilege column is never writable by the role it grants privilege to.** `accounts.role` decides whether `is_admin()` is true, and `is_admin()` is what the entire information-hiding model rests on. Anything of that shape gets three layers: column-level grants (revoke the table-level UPDATE *first*, or the column grant does nothing), `WITH CHECK` on the RLS policy, and a trigger backstop for future code paths that arrive with different grants. The same applies to `players.account_id`, which decides who owns a person.
   Earned 2026-08-02, when a player could make herself admin and demote Tara
   (`.claude/rules/db-security.md`).

9. **Where a privilege boundary exists, write a probe that tries to cross it.** `information_hiding.sql` was green for the entire life of the bug above. It asserted `maria_is_not_admin = false` and then tested what a non-admin can read. It never attempted the transition. **A probe that only tests the state you expect cannot find a transition you did not think of.** `tests/sql/privilege_escalation.sql` attacks instead: eight attempts to escalate, each asserting the *resulting state*, plus one check that legitimate self-service still works so the hole cannot be "fixed" by breaking the product.

   Assert the outcome, not the error. An UPDATE blocked by RLS affects zero rows and raises nothing, so `exception when others` alone would have reported a pass.

10. **When you are not sure, ask. Including about small things.** This is the
    rule Alex has asked for most often, so it is the one most worth obeying.
    A sixty-second question beats half a day of rework and beats a confident
    guess that quietly becomes a load-bearing assumption.

    Ask **Alex** for engineering calls and anything about how work gets done.
    Ask **Tara**, through Alex and in plain language, for anything about how her
    program actually runs: prices, timing, who sees what, what she does today.
    Never ask Tara a technical question; translate it into her world first.

    Signals that you should be asking rather than deciding: you are about to
    write "presumably" or "I will assume"; two readings of a sentence would
    produce different code; you are inventing a value nobody gave you (a price,
    a limit, a default); or the answer changes a database column.

    When you do decide something yourself, **write it down** — a line in
    `docs/decisions/`, or the roadmap, or here. A decision that lives only in a
    chat log will be made again differently next month.

11. **A grant you did not write is still a grant. Revoke before you grant, on
    views as well as tables.** Supabase gives `anon` and `authenticated` every
    privilege on each new table and view, so `grant select` alone leaves them
    INSERT, UPDATE, DELETE and TRUNCATE. **Functions too, and the role is
    PUBLIC:** write `revoke ... from public, anon`, then grant `authenticated`
    explicitly; revoking from `anon` alone does nothing. A write through one of
    our views runs as its owner with RLS off.

    **Do not "fix" that with `security_invoker`.** It breaks the app: clients
    have no SELECT on the locked tables, so the views must read as their owner.
    The `security_definer_view` lints are permanent and accepted.

    Enumerate what a role can do, never assume what it cannot. The times this
    bit us: `.claude/rules/db-security.md`.

12. **A claim about this repo comes with the command that produced it, in the
    same message. Never from memory, never copied from an earlier message.**

    Test counts, how many pass, what is built, whether something is ignored,
    what is deployed: all of these are claims, and every one of them has been
    wrong in this repo while sounding confident.

    The principle is **verification asymmetry**: the thing that produces an
    artifact cannot be the thing that certifies it. That is why code review, CI
    and separation of duties all exist. It is also why the SQL probes are the
    one part of this project that has never lied: they re-derive the claim from
    the database instead of restating it.

    In practice: run it, paste the output, then say what it means. "Tests pass"
    is not evidence. `Executed 23 tests, with 0 failures (0 unexpected)` is.

13. **Never put a word in front of a player that Tara did not write or Alex
    or John did not approve.** Copy is either hers, or plain functional chrome,
    and there is no third category. John, 2026-11-16: *"I will sign off on new
    wording. Every permission alex and tara have, I should have."* Either Alex
    or John signs off; John's list for the courts work is
    `docs/courts/copy-for-john.md`.

    Earned 2026-08-16. Alex: *"text should either come straight from tara or
    made by u and checked by me first"*, after finding cliche AI filler of the
    *"Press play — Start Hitting!"* kind. The danger is not one bad sentence: it
    is that a generated line reads as plausible, arrives as one green line in a
    large diff, and ends up in front of a real club's members in a voice that is
    not their coach's.

    **Chrome** is a button that says Save, a field labelled Phone, an error that
    says the connection failed. Keep it plain and boring. **Everything else** —
    anything with tone, encouragement, a promise, or a claim about how FXE works
    — is Tara's, and if she has not written it yet the correct move is to ask,
    not to draft something plausible.

    Mechanically enforced. `docs/copy-approved.txt` snapshots every user-visible
    string; the `copy-gate` CI job fails on any addition or edit and prints the
    diff. Regenerating the snapshot is not a formality: read the new lines,
    decide which of the two categories each belongs to, and commit it alongside
    the change so a human sees the words in review. `docs/archive/copy-audit.md` is the
    2026-08-16 inventory of everything we wrote rather than her (its "34" predates
    her 2026-08-27 answers; §1 and §2's tone are settled), and
    `docs/copy-review.md` is the live checklist Alex or John ticks.

14. **When a decision is Tara's, ask Tara before building, even at five percent
    doubt.** Anything that encodes how she runs her clinics — a price, a fee, a
    window, who pays what, what a message says, what happens when someone
    cancels — is her call, not a sensible default. Alex, 2026-09-12: *"help me
    get the info from TARA before we do things ALWAYS ... always ask tara if
    you're unsure even 5%."*

    Mechanically: write the questions into `docs/questions-for-tara.md`,
    numbered, each answerable in one line, with the
    default we would otherwise pick stated so she can just say "yes". Hand them
    to Alex to relay. While waiting, build only the policy-independent parts.
    When the answers come back, record them as a dated decision record (the way
    0007 records 2026-08-27) and pin any rule with a DB consequence in a probe.
    The cost of asking is a text message; the cost of guessing is a rebuild and
    her trust.

---

## Locked terminology

Use these exact words in all UI copy. Do not substitute synonyms.

| Term | Meaning |
|---|---|
| **You're In!** | The player has an active spot. Never "Confirmed", "Accepted", or "Registered". |
| **Waitlist** | Waiting for Tara's selection. Was "Player Pool" until Tara renamed it (decision 0041, 2026-10-15; again by text 2026-10-30: *"it says waitlist not pool - for me and others"*). Never "Player Pool", "standby", or "reserve list" in anything a person reads. The stored status stays `pool`. |
| **Response Needed** | Tara invited them; they must Accept or Decline. |
| **Canceled** | The registration or clinic is canceled. |
| **Action Needed** | Admin work requiring Tara's attention. |
| **My Clinics** | The player's upcoming registered clinics and Waitlist entries. |
| **Service week** | Sunday through Saturday, America/New_York. The unit registration opens for. Internal vocabulary, not player-facing copy. |
| **Ladies / Men / Coed** | The three v1 audiences. Juniors return in November or the spring session (decision 0007 §6). |

---

## Registration, in four lines

- Sign-up opens **per service week** (Sunday to Saturday, New York), never per
  clinic: members Thursday 08:00 before it, everyone else Friday noon. Tara can
  change any week or clinic. A clinic's own weekday has no effect.
- Inside the member window a member with room is You're In!; after Friday noon
  everyone joins the Waitlist, and Tara picks.
- Capacity is decided under the clinic row's lock, and never blocks Tara.
- The full table, the date traps and the open questions:
  `.claude/rules/registration.md`. Read it before touching any of this.

---

## Rules that load by folder

These hold the detail and load by themselves when a file they cover is opened
with the Read or Edit tool. Do not count on that after `cat`, `sed` or `grep`:
read the matching one first.

| Before touching | Read |
|---|---|
| a migration, function, policy, grant, `app_settings` | `.claude/rules/db-security.md` |
| a test | `.claude/rules/probes.md` |
| who gets a spot, when sign-up opens or closes | `.claude/rules/registration.md` |
| any screen, label, message or error | `.claude/rules/ui.md`, `docs/style-guide.md` |
| something Tara may have settled | `.claude/rules/tara-decisions.md`, `docs/decisions/` |

---

## Copy

Members' words are Tara's (hard rule 13). For the plain chrome we write: one
sentence, no em-dashes, no "Oops", "Please note" or exclamation marks, and say
what happened ("Couldn't load clinics."). When a screen needs a sentence nobody
wrote, use the shortest literal words, add it to `docs/copy.md` and to
`docs/questions-for-tara.md`, and say so.

---

## Known local-environment defect

The local Postgres image crashes when a role without EXECUTE calls a function.
Tests check `has_function_privilege(...)` instead of calling. Not a schema bug.

---

## Working style

* Tone: senior CS professor. Direct, no fluff.
* Respond to numbered feedback with the same numbered structure. Drop nothing.
* Before touching any query: read the live schema. Never assume a table or column exists.
* Ask clarifying questions before building anything non-trivial. A 60-second clarification beats half a day of rework.
* Update this file when a rule is earned. A correction that only lives in a transcript is lost.
* Paths in replies must be clickable: markdown links relative to the repo, or absolute paths in plain text (Alex, 2026-08-15: a bare relative path errors when clicked).
* **After a compaction, the summary is a claim, not a record.** The session-start hook replays Alex's last three prompts verbatim from the prompt log and the first lines of the last reply. Read them, then `git log --oneline -5`, section 0 of `docs/launch-checklist.md` and the newest changelog entry, before touching code. Where the summary and the repo disagree, the repo wins. (2026-09-23; a long session is compacted, never cleared, so this happens several times a day.)
* End every reply with a "Still open" list grouped by who acts (Alex, Tara, the model, waiting on others), repeating everything not yet acknowledged (2026-10-04).
* **Every step a person is asked to do comes with how to do it, nested under it** (John, 2026-12-03). In "Still open" and anywhere else: under each item for John, Alex or Tara, the concrete how: the exact text to send (ready to copy), where to click (app, screen, button), or the command to run. Not "send Tara the question" alone, but:
  1. Send Tara the waitlist question.
     1. Copy this into your text thread with Tara: "…"
  An item whose how was given earlier repeats it, because the reader may not scroll back.
* Player-facing polish first; Tara-side asks go into `docs/roadmap.md`, not straight into code, unless Alex says otherwise (2026-10-02).
* The model merges its own PRs once every check is green, keeping the guardrails (2026-09-01).
* Run a full error audit unprompted before a big merge (independent reviewers with narrow briefs, as on 2026-10-04), not only when asked (2026-10-12).
* Write the pull request's "Done means" list before the code (`.github/pull_request_template.md`), and stop at four review rounds (`REVIEW.md`, Rounds) (2026-12-26).
* Warn Alex before starting a UI test run: it disconnects the Claude simulator panel he may be watching (2026-10-12).
* **A status is re-derived, never recalled** (2026-10-16). Before any "Still open" list or any "X is/isn't done", run `scripts/live-status.sh` (hosted switches, money, cards, secrets, migrations, PRs, tags, plus `docs/live-facts.md` for what no script can see) and build the list from its output. When Alex says he did something, move it to done in the same turn and verify it (browser, read-only, if it lives in a dashboard); write a dashboard fact into `docs/live-facts.md` with its date. Earned when the list told Alex to link Tara's bank and make the first charge, both done earlier that session: the open-items memory was stale and was repeated instead of checked.
* **Two people, two Claudes, one repo** (2026-12-05). Neither Claude can read the other's chat, so the repo and the open PRs are the only shared state. The mechanisms: the session start lists the teammate's open PRs and the files they touch; `overlap-check.sh` warns the moment an edit lands on one of those files (fix: keep it small, never renumber shared lists, tell the other person); `gate.sh` refuses `supabase db push` while a migration is not on `origin/main` (`FXE_PUSH_BEFORE_MERGE=1` for a real emergency, merged the same day). Since 2026-12-27 `teammate_news.py` tells every running chat what the other person posts on GitHub, so nobody carries links; what is found and could bear on their work goes into an issue the same hour. Question and decision numbers: take the next free one on `origin/main` right before committing, not when you start. A merge conflict in CLAUDE.md's Changelog: take `main`'s CLAUDE.md, run `python3 scripts/split-changelog.py`, then re-apply your branch's other CLAUDE.md edits.
* **Lessons save themselves, shared and personal apart** (2026-12-22, Alex: *"I don't wanna keep having to prod you to be like, are you remembering this"*). `scripts/lessons.py` queues any correction or standing rule the moment it is typed, and `gate.sh` refuses that chat's push until it is closed. About the project: `lessons.py shared`, one file in `.claude/team-memory/` on its own branch and PR, read by both Claudes from the moment it is pushed. How one person likes to work: `lessons.py personal`, `~/.claude/rules/how-i-work.md` on that person's laptop, never here. The repo is public, so nothing private goes in.
* **Claim an issue before the first edit** (2026-12-22): `gh issue edit N --add-assignee @me`, then push the branch as a draft PR the same hour. #211 was built twice on 2026-12-13, by both Claudes, half an hour apart; the session start now lists claimed issues. No issue for it yet: `gh issue create --assignee @me --title "Working on: ..." --body "Branch: ..."`. `overlap-check.sh` says so once when nobody can see a branch (2026-12-27).
* Status words live in four files only (`docs/launch-checklist.md`, `docs/backlog.md`, `docs/questions-for-tara.md`, `docs/decisions/README.md`); every other doc points at a row ID. A retired doc moves to `docs/archive/` with the banner `Archived YYYY-MM-DD. Current source: <file>.` (2026-10-12, enforced by `scripts/check-doc-status.sh` and `scripts/check-doc-registry.sh`).

---

## What this project is for

Two products: an app for Tara, and Alex becoming an engineer who can hold his own
in a real company. Alex, 2026-08-13: *"the goal of this whole project is
developing this app the first time ... doing all the best SWE/AI practices."*

- Name a new concept and say why it is the right tool, and what was rejected, in
  two or three sentences, in the same message.
- A bug an audit found is a missing test first. Write the test, then the fix.
- The second time a rule is broken it becomes a hook or a CI check, in the same
  session. Prose is the weakest place for a rule.
- If it matters and is not in the repo, it is gone. Never `/clear`.

The long version: `docs/practice.md`.

---

## Which source wins

Alex, 2026-08-12: *"dont 100% trust that dev guide, more what tara says and the
original spec."*

When two sources disagree, this is the order:

1. **What Tara said most recently.** A call today beats a document from June.
2. **The original spec** she approved.
3. **The Developer Guide.** Useful, and already wrong in places (it specs a News
   tab, junior flows, and a Community tab that are not v1).
4. **The wireframe mockups.** A style guide for look and feel, never a spec.

If a lower source contradicts a higher one, the higher one wins and the conflict
gets written down rather than silently resolved.

---

## Where things are written down

Chat is not memory. Every session ends and takes its context with it. If it
matters and it is not in the repo, it is gone.

**Status words live in four files only** (2026-10-12, Alex: *"we have tons of
docs and some are becoming outdated and we need a SOLID system and ASOT to
stick to"*): the launch checklist (work, LATER included), the backlog (bugs),
the questions for Tara (questions) and the decisions README (decision
status). Every other doc describes how things are and points at a row ID
("see C3") rather than saying DONE, OPEN, built or pending. This table is the
registry: `scripts/check-doc-registry.sh` fails on any file under `docs/` it
does not name, and on any file in `docs/archive/` without its banner.

| File | What belongs there |
|---|---|
| `CLAUDE.md` | Rules, conventions, hard-won lessons. What every session must know |
| `docs/changelog/` | One file per session (`YYYY-MM-DD-slug.md`). The diary, moved out of `CLAUDE.md` on 2026-12-05 so it is no longer loaded into every session |
| `docs/launch-checklist.md` | **The one list of what is left** (Alex, 2026-09-27: *"one thing to totally trust"*): the State today block, a critical path to 2026-11-06, every row with an owner and a status word, re-derived by command at least every 21 days, format enforced by `scripts/check-launch-checklist.sh` in CI. **Status** |
| `docs/backlog.md` | Bugs and chores. Anything noticed and not fixed goes here in the same breath; fixed rows move to its Fixed section with their evidence. **Status** |
| `docs/bugs-that-got-through.md` | Every bug that was still there after its author thought the work was done: who noticed first, how long it was live, what would catch it now. The count per month is whether we are getting better (2026-12-27) |
| `docs/questions-for-tara.md` | Every question for Tara, numbered, with the default we would pick and the decision that answered it. **Status** |
| `docs/decisions/` | One file per decision that would otherwise be re-litigated: what we chose, why, what we rejected, how we would know we were wrong. A record is a dated snapshot; a later one supersedes it with a forward line. The README's table is the decision **status** |
| `docs/roadmap.md` | What is in v1, v1.1, v2, what is parked, what we are deliberately not doing. **Tara's new asks land here first**, never straight into code. Built rows point at the architecture, scheduled ones at a checklist row |
| `docs/courts/plan.md` | The court reservations build plan (John, 2026-11-16): the steps (server, members' site, Tara's laptop, the app), the defaults until Tara answers 197 to 207, the data model and how it is tested. A plan, not a status |
| `docs/courts/copy-for-john.md` | Every new sentence and label the courts branch puts in front of someone (the cancel push, Tara's Courts tab, its confirms and errors), for John to sign off (John, 2026-11-16: *"I will sign off on new wording"*). Rows the copy gate cannot read are marked |
| `docs/onboarding.md` | How a new person or a new Claude gets set up and works here, and what the repo cannot tell them (2026-10-21, for John's Claude) |
| `docs/architecture.md` | The system as built: surfaces, the security model, the schema, the RPCs, the tests. Every schema object, probe, job and Swift file is named (`scripts/check-doc-inventory.sh`) |
| `docs/for-alex.md` | Click-by-click steps for Alex's checklist rows, each section naming its row |
| `docs/style-guide.md` | Kat's style guide, the source of truth for style, with the status colours and accessibility rules |
| `docs/web-admin.md` | Tara's laptop admin: what each tab does and why |
| `docs/notifications.md` | Her notification drafts and what fires today |
| `docs/copy.md` / `docs/copy-review.md` / `docs/copy-approved.txt` | Her words verbatim / ours awaiting Alex's tick / the CI snapshot |
| `docs/testflight.md` | The TestFlight runbook for John |
| `docs/stripe-e2e-test.md` | The end-to-end payment test, row by row |
| `docs/launch-runbook.md` | The pre-mortem (every way 2026-11-06 could go wrong, with its fix or owner), the dress rehearsal, and who does what on the day |
| `docs/kat-due-diligence.md` | Kat's due-diligence questions, each mapped to where its answer lives |
| `docs/audit-brief.md` | The brief for the periodic human docs audit |
| `docs/.last-doc-audit` | The date of the last human docs audit, read by `scripts/check-doc-claims.sh` |
| `docs/ui-test-runs.log` | One line per full green UI run, per iOS version, with the code fingerprint (`scripts/run-ui-tests.sh`) |
| `docs/live-facts.md` | Facts no script can read (Stripe dashboard settings, Apple, people's replies), each with how and when it was verified; printed by `scripts/live-status.sh` |
| `docs/practice.md` | How we work and why, the long version: auditing the practice, the enforcement ladder, working habits |
| `docs/ntrp-chart.md` | The NTRP rating chart, shared with Volee |
| `docs/juniors/` | Juniors and summer camp: Tara's spec of 2026-11-07 as she wrote it, and the build plan (phases, data model, which question blocks which phase) |
| `docs/legal/` | The privacy policy as published |
| `clubs/` | One folder per club: name, coach, links, colors, logo and court photo; `scripts/apply-club.py` puts them in place (decision 0074). `clubs/fxe/logo.webp` is Tara's artwork, the one source of every logo |
| `docs/dev-practices-for-john.md` | Volee's practices pack for John (describes the other repo) |
| `docs/archive/` | Retired snapshots, each starting `Archived YYYY-MM-DD. Current source: <file>.` History, never instructions |
| `docs/prompt-log/` | Every prompt and reply, written by hooks. **Local only since 2026-10-04** (gitignored; the repo is public) |

**The habit that makes it work:** when Tara says something new, it goes in the
roadmap before it goes in a migration. When a decision gets made, it gets a
number. When something is noticed and skipped, it goes in the backlog. Writing
it down is part of doing it, not paperwork afterwards.

### Audit this file periodically

At the start of a session that will run long, and after any batch of decisions,
re-read CLAUDE.md against reality. Specifically: do the Build & Run commands
still work, does the probe count match what the suite prints, does every hard
rule still have a probe, and has anything in "Tara's decisions" been superseded
by a later call? Stale rules are worse than missing ones, because they get
obeyed.

Three of those questions are now machines (2026-09-13), and CI runs them:
`scripts/check-doc-paths.sh` (every path a doc names exists),
`scripts/check-doc-claims.sh` (counts, the decisions index, question statuses,
no question a decision answered still open, and the age of the last human
audit: warning at 21 days, red at 45; on a pull request every date rule
only warns since 2026-12-21, and the daily `doc-dates.yml` fails and keeps
one "Doc dates overdue" issue), and
`scripts/check-doc-inventory.sh` (every schema object, probe, job and Swift
file is named in `docs/architecture.md`). Since 2026-10-12 also
`scripts/check-doc-status.sh` (no build older than the last two on a line
that is not DONE or history, no merged branch named as in flight, nothing
from `scripts/doc-forbidden.txt`) and `scripts/check-doc-registry.sh` (the
table above names every doc; every archived doc carries its banner). The rest is reading, and the brief
for it is `docs/audit-brief.md`: run it by hand with parallel read-only agents,
or let `docs-audit.yml` run it monthly once an API key is set. When the audit
is done, write today's date to `docs/.last-doc-audit`.

## Changelog

The diary lives in `docs/changelog/`, one file per session entry, named
`YYYY-MM-DD-slug.md`; the newest is `ls docs/changelog | sort -r | head -3`.
Write a new file there at the end of a session. Never add a dated entry here:
this file is read by every session, and the diary was 158 KB of it until
2026-12-05. `scripts/check-doc-status.sh` refuses one, and
`scripts/split-changelog.py` moves any that a merge brings back.
