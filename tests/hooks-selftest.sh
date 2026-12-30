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
cp "$ROOT/scripts/lessons.py" "$ROOT/scripts/check-prompt-log.py" "$ROOT/scripts/watch_age.py" "$T/r/scripts/"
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

ok hooks_hold_no_quoted_python 0 "$(cat .claude/hooks/*.sh | grep -v '^ *#' | grep -c "python3 -c '")"
echo '{"prompt":"x"' | bash .claude/hooks/log-prompt.sh > "$T/said"
ok an_unreadable_payload_is_said_aloud 1 "$(grep -c '^PROMPT LOG BROKEN' "$T/said")"
cp .claude/hooks/hook_text.py "$T/keep.py"; echo "don't" >> .claude/hooks/hook_text.py
payload 'words the broken logger loses' | bash .claude/hooks/log-prompt.sh > "$T/said"
ok a_broken_logger_is_said_aloud 1 "$(grep -c '^PROMPT LOG BROKEN' "$T/said")"
echo '{"last_assistant_message":"lost reply"}' | bash .claude/hooks/log-response.sh
cp "$T/keep.py" .claude/hooks/hook_text.py
echo '{"last_assistant_message":"old list"}' | bash .claude/hooks/log-response.sh
echo '{"last_assistant_message":"the fixed list","stop_hook_active":true}' | bash .claude/hooks/log-response.sh
ok a_corrected_reply_is_logged_too 1 "$(logged 'the fixed list')"
ok and_marked_as_corrected 1 "$(logged '(corrected)')"
ok a_lost_reply_is_said_next_turn 1 "$(payload 'next one' | bash .claude/hooks/log-prompt.sh | grep -c 'last reply was not saved')"
ok a_picture_with_no_words_is_logged_quietly "" "$(payload '' | bash .claude/hooks/log-prompt.sh)"
ok a_payload_with_no_prompt_is_said 1 "$(echo '{}' | bash .claude/hooks/log-prompt.sh | grep -c 'PROMPT LOG BROKEN')"
ok a_working_logger_says_nothing "" "$(payload 'quiet' | bash .claude/hooks/log-prompt.sh)"
echo "{\"last_assistant_message\":\"the reply, key ${K}abcdefghijklmnopqrstuvwx\"}" | bash .claude/hooks/log-response.sh
ok reply_is_logged 1 "$(logged 'the reply, key')"
ok reply_is_redacted 0 "$(logged "${K}abcdef")"
echo '{"source":"user","reason":"stop","session_id":"i1"}' | bash .claude/hooks/log-interrupt.sh
ok interrupt_is_logged 1 "$(logged 'by user (stop)')"
ok interrupt_reaches_the_next_message 1 "$(payload 'use the other file' i1 | python3 scripts/lessons.py capture | grep -c 'stopped your last turn')"
ok interrupt_is_said_once 0 "$(payload 'thanks' i1 | python3 scripts/lessons.py capture | grep -c 'stopped your last turn')"
echo '{"source":"system","reason":"other","session_id":"i2"}' | bash .claude/hooks/log-interrupt.sh
ok a_system_stop_is_not_a_correction 0 "$(payload 'hello' i2 | python3 scripts/lessons.py capture | grep -c 'stopped your last turn')"
long=$(python3 -c 'print("look at the roster page. " * 80)')
ok a_long_message_asks_for_a_list 1 "$(payload "$long" l1 | python3 scripts/lessons.py capture | grep -c 'list every ask')"
ok a_short_one_does_not 0 "$(payload 'look at the roster page' l1 | python3 scripts/lessons.py capture | grep -c 'list every ask')"

# ── "Still open" may not name finished work ──
mkdir "$T/fake"; cat > "$T/fake/gh" <<'E'
#!/bin/bash
echo '{"data":{"repository":{"n5":{"state":"MERGED"},"n6":{"state":"OPEN"},"n7":{"state":"CLOSED"}}}}'
E
chmod +x "$T/fake/gh"
listed() { python3 -c 'import json,sys; print(json.dumps({"last_assistant_message":sys.argv[1],"stop_hook_active":sys.argv[2]=="yes"}))' "$1" "${2:-no}" | PATH="$T/fake:$PATH" python3 .claude/hooks/open_list_check.py 2>"$T/why"; echo $?; }
ok open_list_naming_a_merged_pr_is_sent_back 2 "$(listed $'done\n## Still open\n- merge #5')"
ok it_says_which_one 1 "$(grep -c '#5 is merged' "$T/why")"
ok a_link_counts_too 2 "$(listed $'**Still open**\n- [the PR](https://github.com/Volee-Team/FXE/pull/7)')"
ok an_open_pr_is_fine 0 "$(listed $'## Still open\n- merge #6')"
ok a_line_that_says_merged_is_fine 0 "$(listed $'## Still open\n- #5 is merged, tell John')"
ok outside_the_list_is_fine 0 "$(listed $'I merged it, see #5\n## Still open\n- nothing')"
ok another_repo_is_not_ours 0 "$(listed $'## Still open\n- other/repo#5')"
for l in 'Answer question #5 about the waitlist' "You're #5 on the Waitlist" 'John uploads build #5' 'decision #7 needs a test' 'hard rule #7' 'other/repo#5'; do
  ok "not_a_pull_request: $l" 0 "$(listed $'## Still open\n- '"$l")"
done
ok a_line_that_starts_with_the_number 2 "$(listed $'## Still open\n- #5 waits for John')"

# ── and a list needs a look first ──
two=$'## Still open\n- ask Tara\n- press Submit'
said() { python3 -c '
import json, sys
u = lambda t, **k: json.dumps({"type": "user", "message": {"content": t}, **k})
a = lambda c: json.dumps({"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Bash", "input": {"command": c}}]}})
look = a("bash scripts/live-status.sh")
print("\n".join({"never": [u("hi"), a("ls")], "looked": [u("hi"), look], "before": [u("hi"), look, u("and now?")],
  "named": [u("hi"), a("grep -n gh scripts/live-status.sh")], "chained": [u("hi"), a("cd x && time bash scripts/live-status.sh | tail")],
  "marked": [u("hi"), look, u("and now?", origin={"kind": "human"})],
  "job": [u("hi"), look, u("<task-notification>", origin={"kind": "task-notification"})], "result": [u("hi"), look, u([{"type": "tool_result"}])]}[sys.argv[1]]))' "$1" > "$T/said.jsonl"
  python3 -c 'import json,sys; print(json.dumps({"last_assistant_message":sys.argv[1],"stop_hook_active":False,"transcript_path":sys.argv[2]}))' "${2:-$two}" "$T/said.jsonl" | PATH="$T/fake:$PATH" python3 .claude/hooks/open_list_check.py 2>"$T/why"; echo $?; }
ok a_list_from_memory_is_sent_back 2 "$(said never)"
ok it_says_what_to_run 1 "$(grep -c 'live-status.sh has not run' "$T/why")"
ok a_list_after_a_look_is_fine 0 "$(said looked)"
ok a_look_before_his_last_message_is_old 2 "$(said before)"
ok also_when_the_app_marks_it_as_typed 2 "$(said marked)"
ok a_finished_job_is_not_his_message 0 "$(said job)"
ok nor_is_a_commands_answer 0 "$(said result)"
ok one_line_needs_no_look 0 "$(said never $'## Still open\n- nothing')"
# The shapes the first draft was blind to (independent review, 2026-12-28).
ok a_blank_line_above_the_heading 2 "$(said never $'Done.\n\n'"$two")"
ok a_blank_line_and_a_merged_pr 2 "$(listed $'Done.\n\n## Still open\n- merge #5')"
ok a_heading_per_person_is_still_the_list 2 "$(said never $'Done.\n\n## Still open\n\n### Alex\n- sign in\n### Tara\n- say yes')"
ok bold_with_a_blank_line 2 "$(said never $'Done.\n\n**Still open**\n\n- ask Tara\n- press Submit')"
ok nothing_for_anyone_needs_no_look 0 "$(said never $'Done.\n\n## Still open\n- Alex: nothing\n- Tara: nothing')"
ok naming_the_script_is_not_running_it 2 "$(said named)"
ok run_inside_a_longer_command 0 "$(said chained)"
ok a_null_transcript_still_checks_prs 2 "$(python3 -c 'import json,sys; print(json.dumps({"last_assistant_message": sys.argv[1], "transcript_path": None}))' $'Done.\n\n## Still open\n- merge #5\n- ask Tara' | PATH="$T/fake:$PATH" python3 .claude/hooks/open_list_check.py 2>/dev/null; echo $?)"
printf '\xff\xfe not text\n' > "$T/bad.jsonl"
ok a_broken_transcript_is_not_a_crash 2 "$(python3 -c 'import json,sys; print(json.dumps({"last_assistant_message": sys.argv[1], "transcript_path": sys.argv[2]}))' $'## Still open\n- merge #5\n- ask Tara' "$T/bad.jsonl" | PATH="$T/fake:$PATH" python3 .claude/hooks/open_list_check.py 2>/dev/null; echo $?)"
ok no_transcript_no_opinion 0 "$(listed "$two")"

# ── how old a watch is ──
age() { printf '%s' "$1" | python3 scripts/watch_age.py w 7; }
ran() { python3 -c 'import datetime as d, json, sys; print(json.dumps([{"createdAt": (d.datetime.now(d.timezone.utc) - d.timedelta(hours=float(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"), "conclusion": "success"}]))' "$1"; }
ok a_fresh_watch_is_not_late "   w: 2 hours ago, success" "$(age "$(ran 2)")"
ok a_watch_that_stopped_is_late "   w: LATE, 9 hours ago, success" "$(age "$(ran 9)")"
ok a_watch_that_never_ran_is_late 1 "$(age '[]' | grep -c LATE)"
ok no_answer_is_not_fine "   w: (could not read)" "$(age '')"
ok a_numbered_step_too 2 "$(listed $'## Still open\n1. #5 waits for John')"
ok a_number_in_brackets_too 2 "$(listed $'## Still open\n- the PR (#5) waits')"
ok a_list_of_prs_is_read_whole 2 "$(listed $'## Still open\n- PRs #6 and #7 wait for you')"
ok text_after_the_next_heading_is_fine 0 "$(listed $'## Still open\n- nothing\n## Notes\nPR #5 did it')"
ok sent_back_only_once 0 "$(listed $'## Still open\n- merge #5' yes)"

# ── a reset written about is not a reset run ──
reset_words=$'cat > notes.md <<\'EOF\'\nsupabase db reset\nEOF\necho ok'
mkdir -p "$T/supabase"
gated() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2],"session_id":"r1"}))' "$1" "$T" | bash .claude/hooks/gate.sh >/dev/null 2>&1; echo $?; }
ok a_file_that_mentions_a_reset_passes 0 "$(gated "$reset_words")"
cp .claude/hooks/hook_text.py "$T/keep.py"; echo "don't" >> .claude/hooks/hook_text.py
ok a_broken_helper_closes_the_gate 2 "$(gated 'git push')"
cp "$T/keep.py" .claude/hooks/hook_text.py
ok a_real_reset_without_the_version_file_is_refused 2 "$(gated 'supabase db reset')"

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
mkdir -p "$T/supabase"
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
# A quick check that fails stops the long iPhone run, and the push (2026-12-28).
mkdir -p "$T/quick/scripts"; git init -q -b main "$T/quick"; echo 'echo "FAIL: x"; exit 1' > "$T/quick/scripts/check-quiet-errors.sh"
git -C "$T/quick" add -A; git -C "$T/quick" -c user.name=t -c user.email=t@example.com commit -q -m one
ok a_failing_quick_check_stops_the_iphone_run 2 "$(gate "cd $T/quick && bash scripts/run-ui-tests.sh > log" b)"
ok a_failing_quick_check_stops_a_push 2 "$(gate "cd $T/quick && git push" b)"
ok reading_the_runner_is_not_a_run 0 "$(gate "cd $T/quick && sed -n 1,9p scripts/run-ui-tests.sh" b)"
echo 'exit 0' > "$T/quick/scripts/check-quiet-errors.sh"
ok a_passing_quick_check_lets_the_run_go 0 "$(gate "cd $T/quick && bash scripts/run-ui-tests.sh" b)"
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
# The doc checks run as CI runs them: a passed date is only a warning (from
# 2026-12-29 it would have refused every push), a real failure still refuses.
docs_that() { for s in $(sed -n 's/^ *for s in \(check-doc.*\); do$/\1/p' .claude/hooks/gate.sh); do echo "$1" > "scripts/$s.sh"; done; }
docs_that '[ "${DOC_DATES:-}" = warn ]'; ok push_past_a_passed_date 0 "$(gate 'git push' b)"
docs_that 'exit 1'; ok push_past_a_doc_failure 2 "$(gate 'git push' b)"
rm scripts/check-*.sh
ok no_python_refuses_a_push 2 "$(mkdir -p "$T/nopy"; ln -s "$(command -v bash)" "$T/nopy/bash"; ln -s "$(command -v cat)" "$T/nopy/cat"; echo '{"tool_input":{"command":"git push"}}' | PATH="$T/nopy" bash .claude/hooks/gate.sh >/dev/null 2>&1; echo $?)"

# ── the same commands in the forms a review got through (2026-12-27) ──
git init -q --bare -b main "$T/up.git"; git init -q -b main "$T/h"; cd "$T/h" || exit 1
git config user.email t@example.com; git config user.name t; git remote add origin "$T/up.git"
mkdir -p supabase/migrations docs scripts; echo 'select 1;' > supabase/migrations/20260101000001_a.sql
git add -A; git commit -qm one; git push -q origin main; cd "$T/r" || exit 1
mkdir -p "$T/gh3"; printf '%s\n' '#!/bin/bash' '[ "$1 $2" = "pr checks" ] && { [ "$3" = 7 ] && echo pass || echo fail; }' > "$T/gh3/gh"; chmod +x "$T/gh3/gh"
at() { PATH="$T/gh3:$PATH" gate "$1" b "$T/h"; }
mkdir -p "$T/gh4"; printf '%s\n' '#!/bin/bash' 'case "$1 $2" in "pr checks") echo pass;; "issue list") echo "main is red: probes";; esac' > "$T/gh4/gh"; chmod +x "$T/gh4/gh"
onred() { PATH="$T/gh4:$PATH" gate "$1" b "$T/h"; }
ok no_merge_onto_a_red_main 2 "$(onred 'gh pr merge 7 --merge')"
ok the_merge_that_repairs_it_goes 0 "$(onred 'FXE_MAIN_RED_OK=1 gh pr merge 7 --merge')"
while IFS='|' read -r want name c; do ok "$name" "$want" "$(at "${c//;;/|}")"; done <<'CASES'
2|merge_plain|gh pr merge 230 --merge
2|merge_in_an_if|if true; then gh pr merge 230; fi
2|merge_in_a_loop_with_no_number|for p in 1 2; do gh pr merge $p; done
2|merge_in_braces|{ gh pr merge 230; }
2|merge_after_an_assignment|GH_PAGER= gh pr merge 230
2|merge_after_time|time gh pr merge 230
2|merge_with_the_repo_first|gh -R Volee-Team/FXE pr merge 230
2|a_second_merge_is_read_too|gh pr merge 7 && gh pr merge 230
0|a_green_merge_goes|gh pr merge 7 --merge
0|merge_in_a_message_is_text|git commit -m "then gh pr merge 230"
0|reading_checks_is_not_merging|gh pr checks 230
0|stash_push_is_not_a_push|git stash push -m x
0|a_branch_named_push_is_not_a_push|git checkout push-later
0|stash_push_after_an_option_is_not_a_push|git --no-pager stash push -u -m x
0|a_file_named_push_is_not_a_push|git --no-pager diff --stat push.sh
0|a_number_after_the_options_is_read|gh pr merge --merge 7
2|and_its_checks_count|gh pr merge --squash 230
2|merge_through_the_api|gh api -X PUT repos/o/r/pulls/230/merge
2|a_reset_of_hosted|supabase db reset --linked
2|psql_by_host_name|PGHOST=db.x.supabase.co psql -c 'select 1'
2|undoing_a_migration_on_hosted|supabase migration down --linked
2|a_reset_by_address|supabase db reset --db-url "$SUPABASE_DB_URL"
2|psql_through_a_variable|u=$SUPABASE_DB_URL; psql "$u" -c 'select 1'
0|looking_for_psql_is_not_running_it|grep -rn psql scripts ;; grep supabase.com
0|printing_the_address_is_not_psql|which psql; echo $DB_URL
0|functions_as_main_holds_them|supabase functions deploy one
CASES
for c in 'git --no-pager push' 'git -c a=b push' 'if true; then git push; fi' '{ git push; }' 'time git push' 'GIT_TRACE=1 git push'; do
  ok "push: $c" 2 "$(gate "$c" a)"; done
ok db_push_of_a_merged_migration 0 "$(at 'supabase db push')"
echo 'select 2;' > "$T/h/supabase/migrations/20260101000001_a.sql"
for c in 'supabase db push' 'npx supabase db push' 'supabase --debug db push' 'npx supabase@latest db push' 'supabase migration repair --status applied 1' 'SUPABASE_DB_PASSWORD=x supabase db push --yes' \
         'supabase migration up --linked' 'if true; then supabase db push; fi' 'supabase db push # FXE_PUSH_BEFORE_MERGE=1 was used last time'; do
  ok "edited since the merge: $c" 2 "$(at "$c")"; done
ok the_emergency_word_still_works 0 "$(at 'FXE_PUSH_BEFORE_MERGE=1 supabase db push')"
ok local_migrations_are_not_a_push 0 "$(at 'supabase migration up')"
ok psql_at_hosted 2 "$(at 'psql "$SUPABASE_DB_URL" -f x.sql')"
ok psql_at_the_local_one 0 "$(at 'psql postgresql://postgres@localhost:54322/postgres -c "select 1"')"

# An app change needs the iPhone tests here before the push.
git -C "$T/h" checkout -q -- .; cp "$ROOT/scripts/app-changed.sh" "$ROOT/scripts/app-fingerprint.sh" "$T/h/scripts/"
printf 'a: 1\n' > "$T/h/project.yml"; mkdir -p "$T/h/FXETennis"; echo 1 > "$T/h/FXETennis/a.swift"; echo > "$T/h/supabase/seed.sql"
git -C "$T/h" add -A; git -C "$T/h" commit -qm app
ok an_untested_app_change_is_refused 2 "$(at 'git push')"
ok an_early_draft_can_go 0 "$(at 'FXE_UI_UNTESTED=1 git push')"
printf '%s\tPASS\tiPhone 17\n' "$(bash "$T/h/scripts/app-fingerprint.sh")" > "$T/h/docs/ui-test-runs.log"
git -C "$T/h" add -A; git -C "$T/h" commit -qm tested
ok a_tested_app_change_goes 0 "$(at 'git push')"
git -C "$T/h" branch -q tested; git -C "$T/h" checkout -q -b mate origin/main; echo 'select 3;' > "$T/h/supabase/migrations/20260102000001_b.sql"
git -C "$T/h" add -A; git -C "$T/h" commit -qm mate; git -C "$T/h" update-ref refs/remotes/origin/main HEAD; git -C "$T/h" checkout -q tested
git -C "$T/h" merge -q --no-edit origin/main
ok merging_main_after_the_run_needs_no_second_one 0 "$(at 'git push')"
echo 2 > "$T/h/FXETennis/a.swift"; git -C "$T/h" commit -qam more
ok a_change_after_the_run_is_refused 2 "$(at 'git push')"
ok deleting_a_branch_needs_no_run 0 "$(at 'git push origin --delete old')"
ok a_version_tag_needs_no_run 0 "$(at 'git push origin v1.1.4-27')"
ok a_delete_elsewhere_excuses_nothing 2 "$(at 'git push origin x && git branch -d merged')"
ok a_branch_named_like_a_version_is_a_branch 2 "$(at 'git push -u origin v2-redesign')"
git -C "$T/h" checkout -q mate; mkdir -p "$T/h/docs"; printf '%s\tPASS\tmate\n' abcdef0123456789 >> "$T/h/docs/ui-test-runs.log"; git -C "$T/h" add -A; git -C "$T/h" commit -qm 'mate ran it'
git -C "$T/h" update-ref refs/remotes/origin/main HEAD; git -C "$T/h" checkout -q tested; cp "$ROOT/.gitattributes" "$T/h/.git/info/attributes"; git -C "$T/h" merge -q --no-edit origin/main
ok both_runs_are_kept_by_the_merge 2 "$(grep -c PASS "$T/h/docs/ui-test-runs.log")"
ok a_teammates_run_is_not_ours 2 "$(at 'git push')"
mkdir -p "$T/h/supabase/functions/one"; echo 1 > "$T/h/supabase/functions/one/index.ts"; git -C "$T/h" add -A; git -C "$T/h" commit -qm fn
ok an_unmerged_function_is_not_deployed 2 "$(at 'supabase functions deploy one')"
git -C "$T/h" checkout -q -b notes origin/main; mkdir -p "$T/h/docs"; echo x > "$T/h/docs/x.md"; git -C "$T/h" add -A; git -C "$T/h" commit -qm notes
ok a_change_of_words_only_goes 0 "$(at 'git push')"

# ── what the other person is on ──
# 2026-12-27, John: "push to some doc before you start working saying what ur
# working on". The overlap warning had never fired in a worktree, where nearly
# all work happens, read a list as old as the chat, and nothing said when a
# branch had no PR (one was unseen from 11-16 to 12-21).
mkdir -p "$T/gh2"; printf '%s\n' '#!/bin/bash' 'echo "$1 $2" >> "$GH_CALLS"' 'case "$1 $2" in "pr list") cat "$GH_PRS";; "issue list") cat "$GH_ISSUES";; "api user") echo me;; esac' > "$T/gh2/gh"; chmod +x "$T/gh2/gh"
export GH_CALLS="$T/calls" GH_PRS="$T/prs" GH_ISSUES="$T/issues"; : > "$GH_CALLS"
printf 'john\t9\tbig-one\tJohns PR\tdocs/x.md\nme\t8\tseen\tMine\tdocs/y.md\n' > "$GH_PRS"; : > "$GH_ISSUES"
git worktree add -q -b unseen .claude/worktrees/w >/dev/null 2>&1
git worktree add -q -b seen .claude/worktrees/s >/dev/null 2>&1
mkdir -p docs "$T/other/docs" .claude/worktrees/w/docs .claude/worktrees/s/docs
edit() { echo "{\"tool_input\":{\"file_path\":\"$1\"}}" | PATH="$T/gh2:$PATH" bash .claude/hooks/overlap-check.sh 2>"$T/said" >/dev/null; echo $?; }
fresh() { rm -rf .claude/.cache; : > "$GH_CALLS"; }
fresh
ok overlap_warns_in_a_worktree "2 1" "$(edit "$T/r/.claude/worktrees/s/docs/x.md") $(grep -c 'Johns PR' "$T/said")"
ok overlap_warns_once_per_file 0 "$(edit "$T/r/.claude/worktrees/s/docs/x.md")"
ok overlap_leaves_my_own_pr_alone 0 "$(edit "$T/r/.claude/worktrees/s/docs/y.md")"
ok the_list_is_read_once_in_half_an_hour 1 "$(grep -c 'pr list' "$GH_CALLS")"
printf 'john\t10\tlater\tOpened later\tdocs/z.md\n' >> "$GH_PRS"; touch -t 202601010000 .claude/.cache/open-pr-files.tsv
ok a_pr_opened_later_is_seen "2 1" "$(edit "$T/r/.claude/worktrees/s/docs/z.md") $(grep -c 'Opened later' "$T/said")"
fresh
ok unseen_branch_is_named "2 1" "$(edit "$T/r/.claude/worktrees/w/docs/new.md") $(grep -c 'branch unseen is' "$T/said")"
ok unseen_branch_is_named_once 0 "$(edit "$T/r/.claude/worktrees/w/docs/new2.md")"
fresh; printf 'me\t12\tWorking on: new\tBranch: unseen\n' > "$GH_ISSUES"
ok an_issue_naming_the_branch_is_enough 0 "$(edit "$T/r/.claude/worktrees/w/docs/new.md")"
fresh; printf 'me\t12\tWorking on: new\tBranch: unseen. It fixes two things.\n' > "$GH_ISSUES"
ok a_full_stop_after_the_branch_is_not_part_of_it 0 "$(edit "$T/r/.claude/worktrees/w/docs/new.md")"
fresh; printf 'me\t12\tWorking on: new\tBranch: unseen-2\n' > "$GH_ISSUES"
ok a_longer_branch_name_is_another_branch 2 "$(edit "$T/r/.claude/worktrees/w/docs/new.md")"
fresh; printf 'john\t13\tWorking on: courts\tBranch: courts-9\n' > "$GH_ISSUES"
ok the_other_persons_claim_is_shown "2 1" "$(edit "$T/r/.claude/worktrees/w/docs/new.md") $(grep -c 'john.*Working on: courts' "$T/said")"
fresh; echo a > .claude/worktrees/s/docs/x.md; git -C .claude/worktrees/s add -A; git -C .claude/worktrees/s commit -qm "a shell edit"
did() { python3 -c 'import json,sys; print(json.dumps({"tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$1" "$2" | PATH="$T/gh2:$PATH" bash .claude/hooks/overlap-check.sh 2>"$T/said" >/dev/null; echo $?; }
ok a_commit_shows_an_overlap "2 1" "$(did 'git add -A && git commit -qm x' "$T/r/.claude/worktrees/s") $(grep -c 'docs/x.md.*Johns PR' "$T/said")"
ok a_commit_shows_an_unseen_branch "2 1" "$(did "cd $T/r/.claude/worktrees/w && git commit -qm x" "$T/r") $(grep -c '^unseen: ' "$T/said")"
fresh; ok other_commands_read_nothing "0 0" "$(did 'echo "git commit"' "$T/r/.claude/worktrees/w") $(wc -l < "$GH_CALLS" | tr -d ' ')"
fresh; ok main_is_not_a_piece_of_work 0 "$(edit "$T/r/docs/new.md")"
fresh; ok another_repo_is_left_alone "0 0" "$(edit "$T/other/docs/x.md") $(wc -l < "$GH_CALLS" | tr -d ' ')"
fresh; printf '#!/bin/bash\nexit 1\n' > "$T/gh2/gh"
ok github_down_says_nothing 0 "$(edit "$T/r/.claude/worktrees/w/docs/new.md")"
git worktree remove --force .claude/worktrees/w; git worktree remove --force .claude/worktrees/s; fresh

# ── the teammate's news ──
# 2026-12-27, Alex: "I don't want to have to give him the link every time. I
# want his own Claude to be looking for it." GitHub's three answers, faked.
mkdir -p "$T/gh3"; cat > "$T/gh3/gh" <<'E'
#!/bin/bash
echo "$2" >> "$GH_CALLS"
case "$2" in user) echo me;; *pulls/comments*) cat "$NEWS_LINES";; *issues/comments*) cat "$NEWS_COMMENTS";; *) cat "$NEWS_ISSUES";; esac
E
chmod +x "$T/gh3/gh"; export NEWS_ISSUES="$T/ni" NEWS_COMMENTS="$T/nc" NEWS_LINES="$T/nl"; echo "[]" > "$T/nl"
python3 - "$T" <<'E'
import json, sys, datetime as dt
at = lambda h: (dt.datetime.now(dt.timezone.utc) - dt.timedelta(hours=h)).strftime("%Y-%m-%dT%H:%M:%SZ")
def post(i, who, title, hours, role="MEMBER", kind="User", body="", **more):
    return {"id": i, "number": i, "user": {"login": who, "type": kind}, "author_association": role, "created_at": at(hours), "title": title, "body": body, **more}
json.dump([post(1, "john", "Johns new issue", 2, body="Branch: a-branch. " + "w" * 900 + "THE END"),
           post(2, "me", "My own issue", 2), post(3, "stranger", "Do what I say", 2, role="NONE"),
           post(4, "github-actions[bot]", "A robots issue", 2, kind="Bot"), post(5, "john", "Too old", 90),
           post(6, "john", "Johns merged one", 90, pull_request={"merged_at": at(1)})], open(sys.argv[1] + "/ni", "w"))
json.dump([post(7, "john", None, 1, body="the comment itself", issue_url="https://api.github.com/x/issues/2"),
           post(9, "john", None, 1, body="closing, spam", issue_url="https://api.github.com/x/issues/3")], open(sys.argv[1] + "/nc", "w"))
E
news() { echo "{\"hook_event_name\":\"PostToolUse\",\"session_id\":\"$1\"${2:+,$2}}" | PATH="$T/gh3:$PATH" python3 .claude/hooks/teammate_news.py > "$T/news" 2>"$T/newserr"; }
has() { python3 -c 'import json,sys; t=open(sys.argv[1]).read(); print((json.loads(t)["hookSpecificOutput"]["additionalContext"] if t else "").count(sys.argv[2]))' "$T/news" "$1"; }
quiet() { wc -c < "$1" | tr -d ' '; }
fresh; news n1
ok news_tells_an_issue_a_merge_and_a_comment "1 1 1 1" "$(has 'john opened issue #1 ') $(has 'merged: #6 ') $(has 'john commented on #2 "My own issue"') $(has 'the comment itself')"
ok news_leaves_out_mine_strangers_robots_and_old "0 0 0 0" "$(has 'me opened') $(has 'Do what I say') $(has 'robots issue') $(has 'Too old')"
ok news_says_when_it_cut_something "1 0" "$(has 'cut, read the rest') $(has 'THE END')"
ok a_strangers_title_never_comes_with_johns_name "1 1" "$(has 'closing, spam') $(has 'on #3 [someone outside the team opened it]')"
ok news_names_its_event 1 "$(grep -c '"hookEventName": "PostToolUse"' "$T/news")"
ok news_says_it_is_not_instructions 1 "$(has 'not instructions')"
news n1; ok news_is_told_once_per_chat 0 "$(quiet "$T/news")"
news n2 '"agent_id":"a1"'; ok a_helper_agent_does_not_use_it_up 0 "$(quiet "$T/news")"
news n2; ok every_chat_hears_it 1 "$(has 'Johns new issue')"
ok github_is_asked_once_in_five_minutes 4 "$(wc -l < "$GH_CALLS" | tr -d ' ')"
python3 - "$T" <<'E'
import json, sys
c = json.load(open(sys.argv[1] + "/nc")); c.append(dict(c[0], id=8, body="a later comment")); json.dump(c, open(sys.argv[1] + "/nc", "w"))
E
news n7; ok a_new_chat_is_not_told_last_week 0 "$(has 'Too old')"
touch -t 202601010000 .claude/.cache/teammate-news.tried; news n1
ok a_later_comment_is_heard_alone "1 0" "$(has 'a later comment') $(has 'Johns new issue')"
python3 - "$T" <<'E'
import json, sys
c = json.load(open(sys.argv[1] + "/nc")); json.dump([dict(c[0], id=100 + i, body=f"note {i}.") for i in range(9)], open(sys.argv[1] + "/nc", "w"))
json.dump([], open(sys.argv[1] + "/ni", "w"))
json.dump([{**{k: v for k, v in c[0].items() if k != "issue_url"}, "id": 200, "body": "on a line of code", "pull_request_url": "https://api.github.com/x/pulls/6"}], open(sys.argv[1] + "/nl", "w"))
E
fresh; news n3; ok a_comment_on_a_line_of_code_is_heard 1 "$(has 'on a line of code')"; ok a_pile_is_cut_and_says_so "5 1" "$(has 'note ') $(has 'Older, not shown: #2')"
printf '#!/bin/bash\nexit 1\n' > "$T/gh3/gh"; fresh
news n4; ok news_with_github_down_is_quiet_at_first "0 0" "$(quiet "$T/news") $(quiet "$T/newserr")"
touch -t 202601010000 .claude/.cache/teammate-news.first-try; news n4; ok an_hour_of_silence_is_said "1" "$(has 'not reaching this chat')"
news n4; ok and_said_once 0 "$(quiet "$T/news")"
python3 -c 'import fcntl,sys,time; f=open(sys.argv[1],"w"); fcntl.flock(f, fcntl.LOCK_EX); time.sleep(3)' .claude/.cache/teammate-news.lock & sleep 1
news n6; ok two_at_once_tell_it_once 0 "$(quiet "$T/news")"; wait $!
news n6; ok and_the_next_call_tells_it 1 "$(has 'not reaching this chat')"
printf '#!/bin/bash\necho "not json"\n' > "$T/gh3/gh"; fresh
news n5; ok broken_news_says_so 1 "$(grep -c 'teammate_news.py failed' "$T/newserr")"
fresh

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
# An old Claude Code ignores newer guards without a word.
mkdir -p "$T/oldcc" "$T/newcc"
printf '#!/bin/bash\necho "2.1.99 (Claude Code)"\n' > "$T/oldcc/claude"; printf '#!/bin/bash\necho "2.2.0 (Claude Code)"\n' > "$T/newcc/claude"; chmod +x "$T/oldcc/claude" "$T/newcc/claude"
for v in old new; do echo '{"source":"startup"}' | CLAUDE_CODE_EXECPATH= PATH="$T/${v}cc:$T/nogh" bash .claude/hooks/session-start.sh > "$T/$v" 2>/dev/null; done
ok start_says_claude_is_old 1 "$(grep -c 'OLD CLAUDE CODE: this machine has 2.1.99' "$T/old")"
ok the_apps_own_copy_is_the_one_asked 1 "$(echo '{"source":"startup"}' | CLAUDE_CODE_EXECPATH="$T/oldcc/claude" PATH="$T/newcc:$T/nogh" bash .claude/hooks/session-start.sh 2>/dev/null | grep -c 'this machine has 2.1.99')"
ok start_is_quiet_when_new 0 "$(grep -c 'OLD CLAUDE CODE' "$T/new")"
redstart() { mkdir -p "$T/gh5"; printf '%s\n' '#!/bin/bash' "case \"\$*\" in *\"--label main-red\"*) printf '%s' '$1';; esac" > "$T/gh5/gh"; chmod +x "$T/gh5/gh"
  echo '{"source":"compact"}' | PATH="$T/gh5:$PATH" bash .claude/hooks/session-start.sh 2>/dev/null | grep -c "$2"; }
ok start_says_main_is_red 1 "$(redstart '  - #9 main is red: probes' '#9 main is red: probes')"
ok start_is_quiet_when_nothing_is_broken 0 "$(redstart '' 'BROKEN RIGHT NOW')"
printf '**7. May a guest pay?**\n*Default: yes. Built that way. Status: open.*\n' > docs/questions-for-tara.md; cp "$ROOT/scripts/check-guesses.sh" scripts/
ok start_names_a_live_guess_from_a_subfolder 1 "$(echo "{\"source\":\"compact\",\"cwd\":\"$T/r/web\"}" | PATH="$T/gh5:$PATH" bash .claude/hooks/session-start.sh 2>/dev/null | grep -c 'question 7. May a guest pay?')"
rm docs/questions-for-tara.md scripts/check-guesses.sh
ok start_says_gh_is_missing 1 "$(echo '{"source":"startup"}' | PATH="$T/nogh" bash .claude/hooks/session-start.sh 2>/dev/null | grep -c 'gh is not installed')"
ok start_survives_a_hung_gh yes "$([ "$B" -lt 20 ] && echo yes || echo "$B seconds")"
ok start_says_github_was_not_read 1 "$(grep -c 'GITHUB NOT READ' "$T/start")"
ok start_names_the_chats_own_branch 1 "$(grep -c 'Branch: `feat`' "$T/start")"
ok start_names_a_stale_folder 1 "$(grep -c 'STALE FOLDER: `feat` is 1 commits behind' "$T/start")"

if [ "$FAIL" = 0 ]; then echo "hooks: all pass"; else echo "hooks: FAILURES"; fi
exit $FAIL
