# 2026-12-26: second opinions, and the leftover permissions

Alex: *"great do all those"*, about the next steps the 2026-12-23 audits left.

- **Supabase's own linter is a probe** (`tests/sql/supabase_lints.sh`). Our
  probes share the blind spots of whoever wrote the schema; these rules were
  written by someone else. The 20 security findings today are all accepted, each
  with its reason. A new one fails the suite, and so does an accepted line that
  is no longer found.
- **Permissions on hosted that no migration wrote** (`20261227000001`): PR #147
  found them on 2026-11-14 and went stale before it merged. Still there on
  2026-12-26. Low harm (`news_reads` is empty, row security held).
  `tests/grants-baseline.txt` is every client privilege the migrations make,
  held true by a probe, and `scripts/check-hosted-grants.sh` compares production
  with it, because a probe only ever sees a fresh database; `live-status.sh` prints it.
- **Reviews stop at four rounds**, and a pull request says what "done" means
  before the code (`REVIEW.md`, `.github/pull_request_template.md`).
- **`audit`**, a workflow both Claudes can run (`.claude/workflows/audit.js`):
  one blind reader per area, then a skeptic who tries to disprove what it found.
- **The Read tool can no longer open `.env.local`** (`.claude/settings.json`).
- **Eleven team notes corrected.** The worst still said the project was on the
  free tier and that Tara blocks a non-member's second 105.
- **Tara answered twelve questions in one go** (decision 0072): every default
  but one, and that one she waved off. What it asks us to build is checklist J13.
- **A picture sent with no words no longer reads as a broken prompt log**
  (`.claude/hooks/hook_text.py`): her answers arrived that way.
