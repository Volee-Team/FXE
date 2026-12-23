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
cp "$ROOT"/.claude/hooks/*.sh "$ROOT"/.claude/hooks/*.py "$T/r/.claude/hooks/"
echo .claude/.cache/ > "$T/r/.gitignore"; echo docs/prompt-log/ >> "$T/r/.gitignore"
git -C "$T/r" add -A; git -C "$T/r" commit -qm one
export CLAUDE_PROJECT_DIR="$T/r"; cd "$T/r" || exit 1
payload() { python3 -c 'import json,sys; print(json.dumps({"prompt":sys.argv[1],"session_id":sys.argv[2]}))' "$1" "${2:-s1}"; }
K='sk-'ant-   # split, so the secret scan does not read a fake key as real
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
payload "${NOTE}the key is ${K}abcdefghijklmnopqrstuvwx" | bash .claude/hooks/log-prompt.sh
ok log_still_redacts_keys 0 "$(logged "${K}abcdef")"

# ── is the log alive? ──
line() { python3 -c 'import json,sys; print(json.dumps({"type":"user","timestamp":"2026-12-22T20:00:00Z","origin":{"kind":"human"},"message":{"content":sys.argv[1]}}))' "$1"; }
line "${NOTE}real words after a note" > "$T/t.jsonl"
ok alive_check_quiet_when_logged "" "$(python3 scripts/check-prompt-log.py "$T/t.jsonl")"
line "${NOTE}a message the hook never wrote" >> "$T/t.jsonl"
ok alive_check_names_a_lost_message 1 "$(python3 scripts/check-prompt-log.py "$T/t.jsonl" | grep -c 'PROMPT LOG BROKEN: 1 of the last 2')"

ok replay_gives_the_exact_words 1 "$(python3 scripts/check-prompt-log.py "$T/t.jsonl" --replay | grep -cx 'a message the hook never wrote')"
: > "$T/empty.jsonl"
ok replay_says_when_it_has_nothing 1 "$(python3 scripts/check-prompt-log.py "$T/empty.jsonl" --replay | grep -c 'REPLAY EMPTY')"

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
for q in 'does the waitlist always show the count?' 'why are you on main' 'Tara said: "members never pay the late fee"' 'you should see a build in testflight now'; do cap "$q" a >/dev/null; done
ok ordinary_sentences_are_not_corrections 0 "$(open)"
ok why_did_you_is_one 1 "$(cap 'why did you skip the check?' z | grep -c 'skip the check')"
CLAUDE_CODE_SESSION_ID=z python3 scripts/lessons.py none test >/dev/null
n=0; for q in 'i keep asking you these things, can you write this down so you are learning?' 'can you please stop saying wrap up?' 'why are you still asking for permission??'; do
  n=$((n+1)); ok "correction_put_as_a_question_$n" 1 "$(cap "$q" "q$n" | grep -c '^  #')"
  CLAUDE_CODE_SESSION_ID="q$n" python3 scripts/lessons.py none test >/dev/null
done
ok gate_open_with_nothing_queued 0 "$(gated a)"
ok correction_is_named_in_the_turn 1 "$(cap "${NOTE}from now on check the live screen first" a | grep -c 'check the live screen first')"
ok correction_refuses_this_sessions_push 2 "$(gated a)"
ok correction_leaves_other_sessions_alone 0 "$(gated b)"
ok correction_is_still_named_next_turn 1 "$(cap 'ok thanks' a | grep -c 'check the live screen first')"
CLAUDE_CODE_SESSION_ID=a python3 scripts/lessons.py saved no/such/file >/dev/null 2>&1
ok a_missing_file_does_not_close_it 2 "$(gated a)"
CLAUDE_CODE_SESSION_ID=b python3 scripts/lessons.py none "wrong chat" >/dev/null 2>&1
ok closing_nothing_is_an_error 1 $?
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
for x in 7045550100 'password: hunter2hunter2' 'ey'JhbGciOiJIUzI1NiIsInR5.'ey'Jpc3MiOiJzdXBhYmFzZSIs; do
  printf -- '---\nname: x\ndescription: "d"\n---\n\n%s\n' "$x" > .claude/team-memory/x.md
  python3 scripts/lessons.py check >/dev/null; ok "private_text_fails_${x:0:8}" 1 $?
done
rm .claude/team-memory/x.md

# ── a shared lesson, with a remote and no gh ──
git init -q --bare "$T/origin.git"; git remote add origin "$T/origin.git"; git push -q origin main
echo 'what happened, why, how' > "$T/body"
mkdir "$T/bin"; for b in git python3 bash; do ln -s "$(command -v $b)" "$T/bin/$b"; done
cap 'always read the row' c >/dev/null
CLAUDE_CODE_SESSION_ID=c PATH="$T/bin" python3 scripts/lessons.py shared read-the-row "Read the row" --body "$T/body" >/dev/null 2>&1
ok shared_works_without_gh 0 $?
ok shared_opens_the_gate 0 "$(gated c)"
ok an_unmerged_lesson_is_listed 1 "$(python3 scripts/lessons.py index | grep -c 'git show origin/lesson/read-the-row.*Read the row')"
CLAUDE_CODE_SESSION_ID=c PATH="$T/bin" python3 scripts/lessons.py shared read-the-row "Read the row" --body "$T/body" >/dev/null 2>&1
ok shared_can_be_retried 0 $?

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

# From the review of 2026-12-22: each of these ran and was let through.
ok push_between_comments_with_apostrophes 2 "$(gate "# don't push yet
git push origin x
# that's it" a)"
ok push_in_a_heredoc_fed_to_a_shell 2 "$(gate "bash <<'EOF'
git push origin x
EOF" a)"
ok push_after_a_here_string 2 "$(gate "grep -c x <<< EOF ; echo
git push
EOF" a)"
ok push_after_an_ansi_quote 2 "$(gate "echo \$'it\\'s' ; git push ; echo 'x'" a)"
ok push_in_bash_dash_c 2 "$(gate 'bash -c "cd . && git push"' a)"
ok push_in_a_substitution 2 "$(gate 'echo "$(cd . && git push)"' a)"
ok push_with_an_unclosed_quote 2 "$(gate "echo don't ; git push" a)"
ok push_in_a_commit_message_is_text 0 "$(gate "git commit -m \"\$(cat <<'EOF'
gate: don't refuse this
git push is only a word here
EOF
)\"" a)"
n=0; for c in "echo 'cd . && GP' | sh" 'bash <<< "cd . && GP"' 'su x -c "cd . && GP"' 'tmux new -d "cd . && GP"' 'source /dev/stdin <<E
GP
E' 'x=${y/ #/}; GP'; do n=$((n+1)); ok "indirect_push_$n" 2 "$(gate "${c//GP/git push}" a)"; done
long=$(python3 -c 'print("echo \x27a\x27 \"b\"\n" * 20000)')
A=$(date +%s); printf '%s' "$long" | python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.stdin.read()}}))' | python3 .claude/hooks/shell_text.py bare >/dev/null
ok a_very_long_command_is_quick yes "$([ $(( $(date +%s) - A )) -lt 6 ] && echo yes || echo slow)"
mkdir -p web
ok push_after_a_relative_cd 2 "$(gate 'cd .. && git push' a "$T/r/web")"
ok push_of_a_repo_under_home 0 "$(HOME=$T gate 'cd ~/other && git push' a)"
ok no_python_refuses_a_push 2 "$(mkdir -p "$T/nopy"; ln -s "$(command -v bash)" "$T/nopy/bash"; ln -s "$(command -v cat)" "$T/nopy/cat"; echo '{"tool_input":{"command":"git push"}}' | PATH="$T/nopy" bash .claude/hooks/gate.sh >/dev/null 2>&1; echo $?)"

# ── session start ──
printf '#!/bin/bash\nsleep 60\n' > "$T/hang"; chmod +x "$T/hang"; mkdir "$T/slow"; ln -s "$T/hang" "$T/slow/gh"
git worktree add -q -b feat "$T/feat" >/dev/null 2>&1
git commit -q --allow-empty -m two; git push -q origin main
A=$(date +%s)
echo "{\"source\":\"startup\",\"cwd\":\"$T/feat\"}" | PATH="$T/slow:$PATH" bash .claude/hooks/session-start.sh > "$T/start" 2>&1
B=$(( $(date +%s) - A ))
echo "{\"source\":\"compact\",\"cwd\":\"$T/r\",\"transcript_path\":\"$T/t.jsonl\"}" | PATH="$T/bin:/usr/bin:/bin" bash .claude/hooks/session-start.sh > "$T/again" 2>&1
ok compaction_puts_the_words_back 1 "$(grep -cx 'a message the hook never wrote' "$T/again")"
mkdir "$T/nogh"; for b in bash git python3 perl sed grep awk cat date mktemp rm cp mkdir head sort tr wc ls dirname touch; do ln -s "$(command -v $b)" "$T/nogh/$b" 2>/dev/null; done
ok start_says_gh_is_missing 1 "$(echo '{"source":"startup"}' | PATH="$T/nogh" bash .claude/hooks/session-start.sh 2>/dev/null | grep -c 'gh is not installed')"
ok start_survives_a_hung_gh yes "$([ "$B" -lt 20 ] && echo yes || echo "$B seconds")"
ok start_says_github_was_not_read 1 "$(grep -c 'GITHUB NOT READ' "$T/start")"
ok start_names_the_chats_own_branch 1 "$(grep -c 'Branch: `feat`' "$T/start")"
ok start_names_a_stale_folder 1 "$(grep -c 'STALE FOLDER: `feat` is 1 commits behind' "$T/start")"

if [ "$FAIL" = 0 ]; then echo "hooks: all pass"; else echo "hooks: FAILURES"; fi
exit $FAIL
