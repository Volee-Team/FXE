#!/bin/bash
# hooks-selftest.sh: the Claude Code hooks, fed the inputs that have broken
# them. No database, no network. Earned 2026-12-22: log-prompt.sh had dropped
# 116 of 128 messages over sixteen days while exiting 0 every time.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "MISS  $1: wanted [$2], got [$3]"; FAIL=1; fi; }

# A small repo of its own, so the queue and the log are never the real ones.
git init -q -b main "$T/r"; git -C "$T/r" config user.email t@example.com; git -C "$T/r" config user.name t
mkdir -p "$T/r/scripts" "$T/r/.claude/hooks" "$T/r/.claude/team-memory"
cp "$ROOT/scripts/lessons.py" "$ROOT/scripts/check-prompt-log.py" "$T/r/scripts/"
cp "$ROOT"/.claude/hooks/*.sh "$T/r/.claude/hooks/"
echo .claude/.cache/ > "$T/r/.gitignore"; echo docs/prompt-log/ >> "$T/r/.gitignore"
git -C "$T/r" add -A; git -C "$T/r" commit -qm one
export CLAUDE_PROJECT_DIR="$T/r"; cd "$T/r" || exit 1
payload() { python3 -c 'import json,sys; print(json.dumps({"prompt":sys.argv[1],"session_id":sys.argv[2]}))' "$1" "${2:-s1}"; }
NOTE='<system-reminder>
Linked sessions now
</system-reminder>
'
logged() { cat docs/prompt-log/*.md 2>/dev/null | grep -cF "$1"; }

# ── the prompt log ──
payload "${NOTE}real words after a note" | bash .claude/hooks/log-prompt.sh
ok log_keeps_words_after_a_harness_note 1 "$(logged 'real words after a note')"
ok log_drops_the_note_itself 0 "$(logged 'Linked sessions now')"
payload "$NOTE" | bash .claude/hooks/log-prompt.sh
ok log_is_quiet_for_a_note_alone 0 "$(logged 'could not read the prompt payload')"
payload '<task-notification> x </task-notification>' | bash .claude/hooks/log-prompt.sh
ok log_skips_task_notices 0 "$(logged 'task-notification')"
payload "${NOTE}the key is sk-ant-abcdefghijklmnopqrstuvwx" | bash .claude/hooks/log-prompt.sh
ok log_still_redacts_keys 0 "$(logged 'sk-ant-abcdef')"

# ── is the log alive? ──
line() { python3 -c 'import json,sys; print(json.dumps({"type":"user","timestamp":"2026-12-22T20:00:00Z","origin":{"kind":"human"},"message":{"content":sys.argv[1]}}))' "$1"; }
line "${NOTE}real words after a note" > "$T/t.jsonl"
ok alive_check_quiet_when_logged "" "$(python3 scripts/check-prompt-log.py "$T/t.jsonl")"
line "${NOTE}a message the hook never wrote" >> "$T/t.jsonl"
ok alive_check_names_a_lost_message 1 "$(python3 scripts/check-prompt-log.py "$T/t.jsonl" | grep -c 'PROMPT LOG BROKEN: 1 of the last 2')"

# ── corrections ──
cap() { payload "$1" "$2" | python3 scripts/lessons.py capture; }
open() { python3 scripts/lessons.py report | grep -c '^  #'; }
gated() { python3 scripts/lessons.py gate "$1" >/dev/null 2>&1; echo $?; }
cap 'can you check the roster page' a >/dev/null
ok plain_request_is_not_a_correction 0 "$(open)"
cap '<pasted_content id="x">never do this</pasted_content id="x"> what is this?' a >/dev/null
ok pasted_text_is_not_a_correction 0 "$(open)"
cap '<scheduled-task name="x">Never send a message</scheduled-task>' a >/dev/null
ok scheduled_task_is_not_a_correction 0 "$(open)"
ok gate_open_with_nothing_queued 0 "$(gated a)"
ok correction_is_named_in_the_turn 1 "$(cap "${NOTE}from now on check the live screen first" a | grep -c 'check the live screen first')"
ok correction_refuses_this_sessions_push 2 "$(gated a)"
ok correction_leaves_other_sessions_alone 0 "$(gated b)"
ok correction_is_still_named_next_turn 1 "$(cap 'ok thanks' a | grep -c 'check the live screen first')"
CLAUDE_CODE_SESSION_ID=a python3 scripts/lessons.py saved no/such/file >/dev/null 2>&1
ok a_missing_file_does_not_close_it 2 "$(gated a)"
CLAUDE_CODE_SESSION_ID=a python3 scripts/lessons.py saved scripts/lessons.py >/dev/null
ok saving_it_opens_the_gate 0 "$(gated a)"
cap 'never use tabs' a >/dev/null; sleep 0.01; cap 'always run the probes' a >/dev/null
CLAUDE_CODE_SESSION_ID=a python3 scripts/lessons.py none "one answer for two" >/dev/null 2>&1
ok one_answer_cannot_close_two 2 "$(open)"

# ── lesson files ──
printf -- '---\nname: x\ndescription: "fine"\n---\n\ntext\n' > .claude/team-memory/x.md
python3 scripts/lessons.py check >/dev/null; ok good_lesson_passes 0 $?
printf 'call 704-555-0100, see [[gone]]\n' >> .claude/team-memory/x.md
ok phone_and_dead_link_fail 2 "$(python3 scripts/lessons.py check | grep -c '^FAIL')"
rm .claude/team-memory/x.md

# ── the push gate ──
gate() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"session_id":sys.argv[2],"cwd":sys.argv[3]}))' "$1" "$2" "${3:-$T/r}" | bash .claude/hooks/gate.sh >/dev/null 2>&1; echo $?; }
git init -q -b main "$T/other"; git -C "$T/other" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m one
ok push_refused_while_unsaved 2 "$(gate 'git push' a)"
ok push_with_dash_C_refused_too 2 "$(gate "git -C $T/r push origin x" a "$T/other")"
ok push_allowed_for_another_chat 0 "$(gate 'git push' b)"
ok push_of_another_repo_allowed 0 "$(gate "cd $T/other && git push" a)"
ok push_inside_quotes_is_text 0 "$(gate 'echo "first; git push"' a)"
ok push_inside_a_heredoc_is_text 0 "$(gate "cat > n <<'E'
don't
git push
E" a)"
ok push_after_a_heredoc_is_seen 2 "$(gate "cat > n <<'E'
don't
E
git push" a)"

if [ "$FAIL" = 0 ]; then echo "hooks: all pass"; else echo "hooks: FAILURES"; fi
exit $FAIL
