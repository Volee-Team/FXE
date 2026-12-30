# Onboarding: a new person or a new Claude on FXE

Written 2026-10-21 for John's Claude, and for anyone after it. Read this
once, then work from the files it points at. It says where things are and
how work is done here; it never says what is done or left (that lives in
the four status files, below), so it does not go stale.

## 1. What you get from the repo, automatically

| Thing | How it reaches you |
|---|---|
| `CLAUDE.md`: the rules, the hard-won lessons, who is who (the diary is `docs/changelog/`, one file per session) | Loaded into every Claude Code session in this folder |
| Team memory: lessons about this project, one per file. Your own preferences go in `~/.claude/rules/how-i-work.md` on your laptop | `.claude/team-memory/`, listed by the session-start hook; add with `scripts/lessons.py` |
| A correction you type is queued until it is saved, and that chat's push waits for it | `scripts/lessons.py`, `.claude/hooks/gate.sh` |
| A warning when the folder is behind `main`, your own open PRs with their age, and issues someone has claimed | `.claude/hooks/session-start.sh` |
| Working state at session start: branch, uncommitted files, recent commits, overdue audits, unread Tara answers | `.claude/hooks/session-start.sh` |
| `CLAUDE.md` holds what every session must know; the detail for a kind of file loads when one is opened | `.claude/rules/` |
| A stopped turn is logged and handed to Claude with your next message; a long message comes with a reminder to list every ask | `.claude/hooks/log-interrupt.sh`, `scripts/lessons.py` |
| A "Still open" list that names a merged or closed PR or issue is sent back once | `.claude/hooks/open_list_check.py` |
| What `/code-review` looks for here | `REVIEW.md`, `supabase/REVIEW.md` |
| A week whose clinics do not open for sign-up together opens an issue, with nobody's laptop on | `.github/workflows/sign-up-times-watch.yml` |
| Guardrails: no merge with a red check, no push that fails the doc checks, no database reset during a UI run | `.claude/hooks/gate.sh`, plus GitHub's 15 required checks on `main` |
| Every doc, decision, question and probe | `git pull` before starting, every time |
| The teammate's open PRs and the files they touch, at session start; a warning the moment an edit lands on one of those files | `.claude/hooks/session-start.sh`, `.claude/hooks/overlap-check.sh` |
| What the teammate just posted (new issues and pull requests, merges, comments), told to every chat in the middle of its work, within about five minutes. Nobody passes links along. Only what is posted is heard, so post findings to an issue | `.claude/hooks/teammate_news.py` |
| Reviewers on Fable: `deep-reviewer` (adversarial, read-only), `deep-researcher` (multi-source), `sql-auditor` (every migration) | `.claude/agents/`; when to use which is `.claude/team-memory/feedback-model-routing.md` |

## 2. Read first, in this order

1. `CLAUDE.md`, all of it, especially the hard rules and "Which source wins".
2. `docs/launch-checklist.md`: the State today block and section 0. This is
   the one list of what is left.
3. `docs/architecture.md`: the system as built.
4. `docs/decisions/README.md`, then the newest three decisions.
5. `docs/questions-for-tara.md`: what is open with Tara, with our defaults.
6. `docs/live-facts.md`, then run `bash scripts/live-status.sh`.

**Status lives in four files only**: the launch checklist (work), the
backlog (bugs), the questions for Tara (questions), the decisions README
(decisions). Any other doc that says "done" or "pending" is a bug.

## 3. Setting up a Mac (once)

```bash
brew install xcodegen supabase/tap/supabase node gh
```

```bash
brew install stripe/stripe-mock/stripe-mock
```

Docker Desktop must be running for the local stack. Then, in the repo:

```bash
supabase start && supabase db reset
```

```bash
cd web && npm ci && npx playwright install chromium
```

```bash
gh auth login
```

```bash
supabase login
```

- **Simulators for the UI tests:** iOS 27 (iPhone 17 Pro) and 26 (iPhone
  SE 3rd generation). `scripts/run-ui-tests.sh` makes its own "FXE UI" copies
  and records green runs in `docs/ui-test-runs.log`; CI refuses a PR whose app
  code has no green record on iOS 27 (`scripts/check-ui-test-record.sh` says why
  26, 18 and 17 are not required there; 26 runs nightly and before a release).
- **Hosted access:** `scripts/live-status.sh` reads hosted through the
  Supabase CLI's login, so it works only if Alex has invited you to the FXE
  organization on supabase.com. Pushing migrations also needs the database
  password in `.env.local` (repo root, gitignored), shared by Alex through
  LastPass, never in chat.
- **The website** deploys itself from GitHub on every merge to `main` that
  touches `web/` (`.github/workflows/deploy-web.yml`, checked byte for byte).
  `scripts/deploy-web.sh` is the manual fallback and needs Alex's Vercel login.

## 4. How work is done here

- **Branch, PR, green, merge.** Never commit to `main`. The model merges its
  own PR once every check is green.
- **Hosted is written only by `supabase db push`** and `supabase functions
  deploy`. Never a hand-written statement, never any other tool that can
  write production (CLAUDE.md, "Hosted is written by supabase db push").
  No test data in hosted, ever.
- **Tests:** `bash tests/run-probes.sh` for SQL; `bash
  scripts/run-ui-tests.sh` (iOS 27) for app
  changes; `cd web && npx playwright test` for the website. A new rule gets a
  test written from Tara's words, shown failing first, one break at a time.
- **Words a player sees** are Tara's or approved by Alex
  (`docs/copy-review.md`); the copy gate in CI fails on anything new.
- **Any claim comes with the command that proved it**, in the same message.
  Before saying what is done or left, run `scripts/live-status.sh`.
- **Tara's answers** go into a dated decision record, verbatim, the same
  turn they arrive.

## 5. Two Claudes on one repo

- **Pull before starting, push before stopping.** Work that only exists on
  one laptop does not exist for the other.
- **Claim work with a draft PR** before starting, so the two never build the
  same thing.
- **Only one person pushes migrations or deploys at a time**, and migration
  file names must be newer than `main`'s newest
  (`scripts/check-migration-versions.sh` enforces it).
- **Team memory edits go through a PR** like any other file, so both
  Claudes see the same lesson.
- **`supabase db push` waits for the merge.** `gate.sh` refuses it while
  any migration file is missing from `origin/main`
  (`FXE_PUSH_BEFORE_MERGE=1` only in a real emergency, merged the same day).
- **A merge conflict in CLAUDE.md**: take `main`'s copy, run
  `python3 scripts/split-changelog.py`, then re-apply your branch's other
  CLAUDE.md edits. The diary is `docs/changelog/`, one file per session,
  so two sessions no longer edit the same lines.
- **Review before merge on Fable.** Run `deep-reviewer` on any PR that
  touches money, privileges, production data or the other person's work,
  and `sql-auditor` on every migration.

## 6. What the repo cannot tell you

| Not in the repo | Where it is, and who to ask |
|---|---|
| The chat history with Alex | His laptop only (`docs/prompt-log/`, gitignored: it holds private details). Anything that mattered was written into a doc, a decision or the changelog; if it is not there, ask Alex |
| Tara's texts | Alex's phone. An answer that has not been pasted into a session is not known; ask Alex |
| Secrets: the database password, Stripe keys, the APNs `.p8`, the App Review login | Supabase secrets, LastPass, Volee LLC's Apple account. Never in the repo or in chat, and never typed by a Claude |
| Stripe's dashboard (Tara's account) | Alex has access; facts read from it go into `docs/live-facts.md` with a date |
| Apple: Developer account, App Store Connect, APNs keys | Volee LLC's account (team FBJXDTHTN4) since the App Transfer of 2026-11-11 (C12); John uploads |
| Supabase and Vercel dashboards | Alex's accounts |
| What is true on hosted right now | `bash scripts/live-status.sh`; never a doc's memory of it |
| Work on another laptop that is not pushed | Ask before starting anything that may overlap |

## 7. Who owns what

| Person | Owns |
|---|---|
| Tara | Every decision about how her program runs, and every word a player reads |
| Alex | Engineering calls, relaying Tara, Stripe and Supabase access |
| John | Uploads to App Store Connect on Volee LLC's account, the APNs key |
| Kat | Product questions and the style guide (`docs/style-guide.md`) |
| Claude | Building, testing, and keeping the docs true |
