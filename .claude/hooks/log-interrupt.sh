#!/bin/bash
# Interrupt hook: one line in the prompt log when a turn is stopped.
#
# Stopping Claude mid-turn is the plainest correction there is, and the log
# showed only what was typed after it (playbook inbox, 2026-12-06). Claude
# Code ignores what this hook prints, so when a person did the stopping it
# leaves a note that `lessons.py capture` hands over with the next message.
set -uo pipefail
HOOKS=$(cd "$(dirname "$0")" && pwd)
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
input=$(cat)
field() { printf '%s' "$input" | python3 "$HOOKS/hook_text.py" field "$1" 2>/dev/null; }
who=$(field source); why=$(field reason); sid=$(field session_id | tr -cd 'A-Za-z0-9-')
mkdir -p docs/prompt-log .claude/.cache
printf '\n### Interrupted · %s · by %s (%s)\n' "$(date '+%H:%M:%S %Z')" "${who:-unknown}" "${why:-no reason given}" >> "docs/prompt-log/$(date +%Y-%m).md"
[ "$who" = user ] && [ -n "$sid" ] && touch ".claude/.cache/interrupted-$sid"
exit 0
