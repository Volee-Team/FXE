#!/bin/bash
# UserPromptSubmit hook: append every prompt Alex writes, verbatim, to a log.
#
# WHY THIS EXISTS
# ---------------
# Alex, 2026-08-13: "the MOST important things i say, info i relay from tara,
# etc literally come from my prompts ... if smth happens or your context is
# running low, then you could look at the convo of the whole entire history of
# the app and have tons of context and see the progression."
#
# On 2026-08-13 a /clear destroyed a session's context and cost roughly a day.
# The docs survived it; the conversation did not. Everything Tara wants reaches
# this repo through Alex typing it, and until now that channel was the only one
# with no durable record. A decision record captures the conclusion. This
# captures the raw input the conclusion came from, including the half-formed
# parts that turn out to matter three weeks later.
#
# This is a MECHANISM, not a discipline. Nobody has to remember to run it.
#
# HOW IT WORKS
# ------------
# Claude Code passes the submitted prompt as JSON on stdin. We append it to
# docs/prompt-log/YYYY-MM.md and print NOTHING when it worked: anything this
# script writes to stdout gets injected into Claude's context. It prints one
# line only when a message could not be saved.
#
# The hook must never block Alex. Every failure path exits 0.
#
# PRIVACY: LOCAL ONLY SINCE 2026-10-04
# ------------------------------------
# docs/prompt-log/ is gitignored (the repo is public). Until 2026-10-04 it
# was committed, which is why the rules below were written for git:
# Whatever gets pasted into a prompt lands in the repository permanently, and
# git history is very hard to scrub. Tara forwards real club emails containing
# hundreds of members' addresses. Those are real people who gave her an address
# for clinic scheduling, not for a GitHub repo.
#
# Rule: redact personal data BEFORE committing the log. `git add -p` the
# prompt-log, read what you are about to commit, and replace any roster,
# address list or phone number with a short note saying what was removed. The
# content that matters for context is what Tara DECIDED, never the addresses.

set -uo pipefail
HOOKS=$(cd "$(dirname "$0")" && pwd)
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0

LOG_DIR="docs/prompt-log"
LOG_FILE="$LOG_DIR/$(date +%Y-%m).md"

mkdir -p "$LOG_DIR" 2>/dev/null || exit 0

# Parse the prompt out of the hook's JSON payload. python3 rather than jq:
# macOS ships python3 and does not ship jq, and a missing tool here would
# silently stop the log without anyone noticing, which is the failure mode this
# whole hook exists to prevent.
# A log nobody can hear breaking is the failure this hook had twice, so it
# says so: what a UserPromptSubmit hook prints reaches Claude in that turn.
broken() {
  printf '\n---\n\n## %s\n\n_(this message could not be logged: %s)_\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$1" >> "$LOG_FILE" 2>/dev/null
  echo "PROMPT LOG BROKEN: this message was not saved to docs/prompt-log/ ($1). Fix .claude/hooks/log-prompt.sh now, then run: python3 scripts/check-prompt-log.py <transcript> --fill"
  exit 0
}
[ -f .claude/.cache/reply-log-broken ] && { rm -f .claude/.cache/reply-log-broken
  echo "PROMPT LOG BROKEN: Claude's last reply was not saved. Fix .claude/hooks/log-response.sh now."; }
PROMPT=$(python3 "$HOOKS/hook_text.py" prompt 2>/dev/null) || broken "the payload could not be read"
[ -n "$PROMPT" ] || broken "the payload had no prompt in it"

# Background-task notices arrive through the same hook as Alex's prompts but
# are written by the harness, not by him. 154 of them had piled into the
# September log by 2026-09-26 and pushed his real messages out of the
# post-compaction replay. They carry no decision; skip them.
case "$PROMPT" in
  "<task-notification>"*|*"[SYSTEM NOTIFICATION - NOT USER INPUT]"*) exit 0 ;;
  # 2026-12-06: messages from Alex's other Claude sessions arrive here too,
  # and five sat in the December log as if he had typed them (the weekly
  # retro reads this log as his words). Ported from the recruiting chat.
  "<cross-session-message"*|"Another Claude session sent a message"*|"<only-harness-notes>") exit 0 ;;
esac

# Header, written once per file.
if [ ! -s "$LOG_FILE" ]; then
  {
    printf '# Prompt log: %s\n\n' "$(date +%Y-%m)"
    printf 'Every prompt Alex submitted this month, verbatim and unedited, newest at the bottom.\n'
    printf 'Written automatically by `.claude/hooks/log-prompt.sh`. Do not hand-edit except to\n'
    printf 'redact personal data before committing (see the header comment in that script).\n\n'
    printf 'This is the raw record. The *decisions* that came out of it live in\n'
    printf '`docs/decisions/`, and the running summary lives in docs/changelog/.\n'
  } >> "$LOG_FILE" 2>/dev/null
fi


# Ids, bank and card numbers, keys and addresses never reach the log
# (hook_text.py redact; Tara sent an SSN and bank details on 2026-09-16).
PROMPT=$(printf '%s' "$PROMPT" | python3 "$HOOKS/hook_text.py" redact) || broken "the redaction step failed"

BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")

{
  printf '\n---\n\n## %s · `%s`\n\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$BRANCH"
  # Fenced as `text` so markdown inside a prompt cannot break the log's own
  # structure. Prompts routinely contain code blocks, tables and stray
  # backticks; a ~~~~ fence is long enough that a pasted ``` cannot close it.
  printf '~~~~text\n'
  printf '%s\n' "$PROMPT"
  printf '~~~~\n'
} >> "$LOG_FILE" 2>/dev/null || broken "the log file could not be written"

exit 0
