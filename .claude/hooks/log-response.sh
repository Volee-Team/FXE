#!/bin/bash
# Stop hook: append Claude's reply, verbatim, to the same log as the prompt.
#
# WHY THIS EXISTS
# ---------------
# Alex, 2026-08-13: "it only makes sense if my prompt and your replies are
# logged, probably exactly ... so i could TRULY restart with just the docs if
# anything happened and you would respond the same."
#
# He is right, and the reason is sharper than "more context is better". A prompt
# log alone records what was ASKED and loses what was DECIDED. Half of this
# project's decisions were made in a reply: the reasoning, the rejected option,
# the number that came back from a command. `docs/decisions/` captures the big
# ones deliberately. This captures everything else, automatically, including the
# parts nobody realised were load-bearing until three weeks later.
#
# Together with log-prompt.sh this makes docs/prompt-log/ a complete transcript.
# The 2026-08-13 /clear cost roughly a day precisely because no such file
# existed. After this, a fresh session can read the log and pick up mid-thought.
#
# HOW IT WORKS
# ------------
# The Stop hook receives JSON on stdin containing `transcript_path`, pointing at
# the session's JSONL transcript. We read the LAST assistant message from it.
# We do not get the reply text directly, which is why this parses a file rather
# than a field.
#
# Writes nothing to stdout. Always exits 0: a logging hook must never be able to
# block or fail a turn.
#
# A reply written after a Stop hook sent the first one back is logged too,
# marked (corrected): it is the one that holds.
#
# PRIVACY: same rule as log-prompt.sh. The log is gitignored since 2026-10-04
# (public repo); redact() still runs so a pasted secret never sits in plain text.

set -uo pipefail
HOOKS=$(cd "$(dirname "$0")" && pwd)
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0

LOG_DIR="docs/prompt-log"
LOG_FILE="$LOG_DIR/$(date +%Y-%m).md"
mkdir -p "$LOG_DIR" 2>/dev/null || exit 0

PAYLOAD=$(cat 2>/dev/null) || exit 0

lost() { mkdir -p .claude/.cache && touch .claude/.cache/reply-log-broken; exit 0; }  # log-prompt.sh says so next turn
REPLY=$(printf '%s' "$PAYLOAD" | python3 "$HOOKS/hook_text.py" reply 2>/dev/null) || lost
[ -z "$REPLY" ] && exit 0
corrected=""; [ "$(printf '%s' "$PAYLOAD" | python3 "$HOOKS/hook_text.py" field stop_hook_active)" = True ] && corrected=" (corrected)"
REPLY=$(printf '%s' "$REPLY" | python3 "$HOOKS/hook_text.py" redact) || lost

{
  # A reply a Stop hook sent back is the corrected one: keep it, it is the truth.
  printf '\n### Claude replied · %s%s\n\n' "$(date '+%H:%M:%S %Z')" "$corrected"
  # ~~~~ fence: long enough that a ``` block inside the reply cannot close it.
  printf '~~~~text\n'
  printf '%s\n' "$REPLY"
  printf '~~~~\n'
} >> "$LOG_FILE" 2>/dev/null || lost

exit 0
