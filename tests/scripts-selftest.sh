#!/usr/bin/env bash
# scripts-selftest.sh: the read-only hosted scripts and two of the scanners do
# what they say, and can fail. Stand-ins for curl and the keychain; no
# database, no network, no real key.
#
#   bash tests/scripts-selftest.sh
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAIL=0
ok() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "MISS  $1: wanted [$2], got [$3]"; FAIL=1; fi; }

# ── hosted-read.sh and live-status.sh ──
# The keychain holds it base64-encoded; decoded it reads stand-in-token.
mkdir -p "$T/bin"
echo 'echo c3RhbmQtaW4tdG9rZW4=' > "$T/bin/security"
# Records the arguments and what came in on stdin, and answers one row.
cat > "$T/bin/curl" <<SH
printf '%s\n' "\$*" >> "$T/args"
case "\$*" in *"-H @-"*) cat >> "$T/stdin" ;; esac
echo '[{"n":1}]'
SH
for c in gh supabase git; do echo 'exit 0' > "$T/bin/$c"; done
for c in "$T"/bin/*; do sed -i.bak '1i\
#!/bin/bash
' "$c"; rm -f "$c.bak"; chmod +x "$c"; done
read_() { rm -f "$T/args" "$T/stdin"; PATH="$T/bin:$PATH" bash "$ROOT/scripts/hosted-read.sh" "$1" >/dev/null 2>&1; echo "$? $([ -f "$T/args" ] && echo sent || echo 'not sent')"; }
ok one_query_is_sent "0 sent" "$(read_ 'select 1')"
ok a_closing_semicolon_is_fine "0 sent" "$(read_ 'select 1; ')"
ok a_second_statement_is_refused "2 not sent" "$(read_ 'select 1; commit; delete from public.payments')"
ok on_its_own_line_too "2 not sent" "$(read_ 'select 1;
commit')"
read_ 'select 1' >/dev/null
ok the_token_goes_in_on_stdin 1 "$(grep -c 'Bearer stand-in-token' "$T/stdin")"
rm -f "$T/args" "$T/stdin"
PATH="$T/bin:$PATH" bash "$ROOT/scripts/live-status.sh" >/dev/null 2>&1
ok live_status_asks_hosted yes "$([ -s "$T/args" ] && echo yes)"
ok live_status_never_shows_the_token_as_an_argument 0 "$(grep -c 'stand-in-token' "$T/args")"

# ── secret-scan.sh: a service-role token, built here so none is in the file ──
git init -q -b main "$T/scan"
token() { python3 -c '
import base64, json, sys
part = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).rstrip(b"=").decode()
print(part({"alg": "HS256", "typ": "JWT"}), part({"iss": "supabase", "role": sys.argv[1]}), "c2lnbmF0dXJl", sep=".")' "$1"; }
scan() { echo "const k = '$1';" > "$T/scan/a.js"; git -C "$T/scan" add -A; (cd "$T/scan" && bash "$ROOT/scripts/secret-scan.sh" 2>&1); }
ok the_public_key_passes "No secrets found." "$(scan "$(token anon)")"
out=$(scan "$(token service_role)")
ok the_service_role_key_fails 1 "$(grep -c 'A service-role key is committed' <<< "$out")"
ok it_says_where 1 "$(grep -c '^a.js:1$' <<< "$out")"
ok it_does_not_print_the_key 0 "$(grep -c 'eyJ' <<< "$out")"

# ── check-rpc-callers.sh: a list line outlives its function ──
git init -q -b main "$T/rpc"
mkdir -p "$T/rpc"/{scripts,docs,web,supabase/migrations}
cp "$ROOT/scripts/check-rpc-callers.sh" "$T/rpc/scripts/"
echo '| J9 | a row | OPEN |' > "$T/rpc/docs/launch-checklist.md"
echo 'sb.rpc("used")' > "$T/rpc/web/a.js"
rpc() { git -C "$T/rpc" add -A; bash "$T/rpc/scripts/check-rpc-callers.sh" 2>&1; }
cat > "$T/rpc/supabase/migrations/1.sql" <<'SQL'
grant execute on function public.used(uuid) to authenticated;
grant execute on function public.waiting(uuid,
  numeric(2,1)) to authenticated;
SQL
echo 'waiting J9' > "$T/rpc/scripts/rpc-without-caller.txt"
ok a_listed_function_passes 1 "$(rpc | grep -c '^OK: .*(2 checked)')"
echo 'typo_or_gone J9' >> "$T/rpc/scripts/rpc-without-caller.txt"
ok a_line_for_no_function_fails 1 "$(rpc | grep -c '^FAIL: .*lists typo_or_gone')"
echo 'waiting J9' > "$T/rpc/scripts/rpc-without-caller.txt"
echo 'revoke all on function public.waiting(uuid, numeric(2,1)) from public, anon, authenticated;' > "$T/rpc/supabase/migrations/2.sql"
ok a_line_for_a_revoked_function_fails 1 "$(rpc | grep -c '^FAIL: .*lists waiting')"
echo 'drop function if exists public.waiting(uuid, numeric(2,1));' > "$T/rpc/supabase/migrations/2.sql"
ok a_line_for_a_dropped_function_fails 1 "$(rpc | grep -c '^FAIL: .*lists waiting')"
echo 'grant execute on function public.waiting(uuid) to authenticated;' > "$T/rpc/supabase/migrations/3.sql"
ok dropped_and_made_again_passes 1 "$(rpc | grep -c '^OK: ')"
: > "$T/rpc/scripts/rpc-without-caller.txt"
ok a_function_nobody_calls_fails 1 "$(rpc | grep -c '^FAIL: waiting is callable')"

# ── production-issues.sh: every problem is told once, and again if it returns ──
mkdir -p "$T/prod/bin"
cat > "$T/prod/bin/gh" <<'SH'
#!/bin/bash
case "$1 $2" in
  "issue list") echo "$*" >> "$GH_KNOWN.asked"; cat "$GH_KNOWN" ;;
  "label create") ;;
  "issue create") echo "$*" >> "$GH_KNOWN.asked"; while [ "$1" != --title ]; do shift; done; echo "create:$2" ;;
  "issue edit") [ "$4" = --body ] && echo "now:$3" || echo "rename:$3:$5" ;;
  "issue comment") echo "comment:$3" ;;
  "issue reopen") echo "reopen:$3" ;;
  "issue close") echo "close:$3" ;;
  *) echo "unexpected: $*"; exit 1 ;;
esac
SH
chmod +x "$T/prod/bin/gh"
prod() { local known=$1 found=$2; shift 2; printf '%s' "$known" > "$T/prod/known"; printf '%s' "$found" > "$T/prod/problems"; : > "$T/prod/known.asked"
  GH_KNOWN="$T/prod/known" PATH="$T/prod/bin:$PATH" bash "$ROOT/scripts/production-issues.sh" "$T/prod/problems" "$@" 2>&1 | paste -sd' ' -; }
stuck=$'stuck-charges|Card charges that never finished|1 charge(s)\n'
ok a_quiet_day_says_nothing "" "$(prod '' '')"
ok a_new_problem_opens_an_issue "create:Card charges that never finished" "$(prod '' "$stuck")"
ok an_open_problem_is_told_once "" "$(prod $'7|OPEN|1|Card charges that never finished\n' "$stuck")"
ok a_closed_one_stays_quiet_while_it_lasts "" "$(prod $'7|CLOSED|1|Card charges that never finished\n' "$stuck")"
ok a_second_stuck_charge_is_told now:7\ comment:7 "$(prod $'7|OPEN|0|Card charges that never finished\n' "$stuck")"
ok a_fall_is_written_down_quietly now:7 "$(prod $'7|OPEN|3|Card charges that never finished\n' "$stuck")"
ok and_opens_a_closed_one_again now:7\ comment:7\ reopen:7 "$(prod $'7|CLOSED|0|Card charges that never finished\n' "$stuck")"
ok a_problem_that_is_gone_is_closed "rename:7:Card charges that never finished (settled) close:7" "$(prod $'7|OPEN|1|Card charges that never finished\n' '')"
ok one_a_person_closed_can_be_told_again "rename:7:Card charges that never finished (settled)" "$(prod $'7|CLOSED|1|Card charges that never finished\n' '')"
ok a_problem_that_returns_is_told_again "create:Card charges that never finished" "$(prod $'7|CLOSED|1|Card charges that never finished (settled)\n' "$stuck")"
# With another label it reads and opens only that label's: main-watch must never
# close a problem production-watch opened, nor the other way round.
prod '' "$stuck" main-red check-main-runs.sh >/dev/null
ok it_reads_only_its_own_label 1 "$(grep '^issue list' "$T/prod/known.asked" | grep -c -- '--label main-red ')"
ok it_opens_under_its_own_label 1 "$(grep '^issue create' "$T/prod/known.asked" | grep -c -- '--label main-red ')"
ok a_red_check_is_not_read_in_the_database 0 "$(grep -c hosted-read "$T/prod/known.asked")"
prod '' "$stuck" >/dev/null
ok with_no_label_it_is_production 2 "$(grep -c -- '--label production ' "$T/prod/known.asked")"

# ── check-main-runs.sh: what is red on main now, and only that ──
M="$T/mainruns"; mkdir -p "$M/bin"
# Answers GitHub's own shape through the script's own filter (-q), so a filter
# that lets the wrong runs or jobs in is seen. jobs-9 is run 9's own answer.
cat > "$M/bin/gh" <<'SH'
#!/bin/bash
all="$*"; while [ $# -gt 0 ] && [ "$1" != -q ]; do shift; done
case "$all" in
  "run rerun"*) [ ! -f "$MAIN/refuse" ] || exit 1; echo "$all" >> "$MAIN/reran"; exit ;;
  *actions/workflows\?*) f=list ;;
  *actions/workflows/*/runs*) f=runs ;;
  *actions/runs/*/jobs*) f=${all#*actions/runs/}; f=jobs-${f%%/*}; [ -f "$MAIN/$f" ] || f=jobs ;;
  *) echo "unexpected: $all" >&2; exit 1 ;;
esac
jq -r "$2" "$MAIN/$f"
SH
chmod +x "$M/bin/gh"
wf() { jq -Rn '{workflows: [inputs | split("\t") | {path: (".github/workflows/" + .[0]), name: .[1], state: (.[2] // "active")}]}' > "$M/list"; }
printf 'probes.yml\tprobes\nold.yml\told\tdisabled_manually\n' | wf
# runs: id, conclusion, attempt, event, status. jobs: runner, name, conclusion, started, completed.
runs() { printf "$1" | jq -Rn '{workflow_runs: [inputs | split("\t") | {id: (.[0]|tonumber), conclusion: .[1], run_attempt: (.[2]|tonumber), event: (.[3] // "push"), status: (.[4] // "completed")}]}'; }
jobs() { printf "$1" | jq -Rn '{jobs: [inputs | split("\t") | {runner_id: (.[0]|tonumber), name: .[1], conclusion: (.[2] // "failure"), started_at: (.[3] // "10:00"), completed_at: (.[4] // "10:30")}]}'; }
mainruns() { runs "$1" > "$M/runs"; jobs "$2" > "$M/jobs"; rm -f "$M/reran"; MAIN="$M" GH_REPO=o/r PATH="$M/bin:$PATH" bash "$ROOT/scripts/check-main-runs.sh" 2>/dev/null; }
reran() { [ -f "$M/reran" ] && echo yes || echo no; }
said=$(mainruns '9\tfailure\t1\n8\tfailure\t1\n7\tsuccess\t1\n6\tfailure\t1\n' '5\tHosted is closed\n0\tBuild\tcancelled\n4\tLint\tsuccess\n4\tUpload\tskipped\n')
ok a_red_main_is_told "probes.yml|main is red: probes|2 run(s) in a row on main did not pass. Newest failed: Hosted is closed, Build. https://github.com/o/r/actions/runs/9" "$said"
ok a_real_failure_is_not_run_again no "$(reran)"
ok a_green_after_a_red_says_nothing "" "$(mainruns '9\tsuccess\t1\n8\tfailure\t1\n' '')"
ok only_finished_runs_of_main_count "" "$(mainruns '9\tfailure\t1\tpull_request\n8\tnull\t1\tpush\tin_progress\n7\tskipped\t1\n6\tneutral\t1\n5\tsuccess\t1\n' '5\tHosted is closed\n')"
ok no_machine_says_nothing_yet "" "$(mainruns '9\tfailure\t1\n' '0\tBuild\n4\tLint\tsuccess\n')"
ok no_machine_is_started_again "run rerun 9 -R o/r --failed" "$(cat "$M/reran")"
# Run 52192770054: no Mac, and then the job that says "the tests did not pass".
ok a_job_that_failed_after_it_says_nothing_yet "" "$(mainruns '9\tcancelled\t1\n' '0\tiOS 27\tcancelled\t00:09\t00:41\n7\tUI tests passed\tfailure\t00:42\t00:43\n')"
ok and_is_started_again_too yes "$(reran)"
ok no_machine_four_times_is_told 1 "$(mainruns '9\tfailure\t4\n' '0\tBuild\n' | grep -c 'gave no machine 4 time(s), so nothing was tested\.')"
ok and_is_left_alone no "$(reran)"
# Runs 52014982185 and two more: a newer run took its place, no job at all.
ok a_run_that_never_began_says_nothing "" "$(mainruns '9\tcancelled\t1\n8\tsuccess\t1\n' '')"
jobs '' > "$M/jobs-9"
ok and_the_red_before_it_stays_red 1 "$(mainruns '9\tcancelled\t1\n8\tfailure\t1\n' '5\tHosted is closed\n' | grep -c '^probes.yml|.*|1 run(s) .*Hosted is closed\. .*runs/8$')"
rm "$M/jobs-9"
touch "$M/refuse"; printf 'a.yml\tA\nb.yml\tB\n' | wf
ok a_refused_restart_is_told_and_the_rest_are_read 2 "$(mainruns '9\tfailure\t1\n' '0\tBuild\n' | grep -c 'could not be started again')"
rm "$M/refuse"; printf 'main-watch.yml\tMain watch\n' | wf
ok main_watch_never_reports_itself "" "$(mainruns '9\tfailure\t1\n' '5\tHosted is closed\n')"
printf 'doc-dates.yml\tdoc dates\n' | wf
ok a_passed_date_does_not_stop_the_line "" "$(mainruns '9\tfailure\t1\n' '5\tStrict verdict\n')"
printf '' | wf; ok an_empty_answer_is_a_failure 1 "$(mainruns '' '' >/dev/null; echo $?)"
# main-watch.yml hears only the workflows it names.
unheard=$(cd "$ROOT/.github/workflows" && for f in *.yml; do case "$f" in (main-watch.yml|doc-dates.yml|ui-tests.yml) continue ;; esac
  n=$(sed -n 's/^name: //p' "$f" | head -1); grep -qxF "      - $n" main-watch.yml || echo "$n"; done)
ok main_watch_hears_every_workflow "" "$unheard"

# ── check-bug-log.sh ──
B="$T/buglog"; git init -q -b main "$B"; mkdir -p "$B"/{scripts,docs}; cp "$ROOT/scripts/check-bug-log.sh" "$B/scripts/"
git -C "$B" config user.email t@example.com; git -C "$B" config user.name t
row='| 2026-12-01 | user | silent | 3 | It broke | Nothing yet |'
echo "$row" > "$B/docs/bugs-that-got-through.md"; echo '## Fixed' > "$B/docs/backlog.md"
git -C "$B" add -A; git -C "$B" commit -qm one
bugs() { SINCE=main~0 bash "$B/scripts/check-bug-log.sh" 2>&1; }
ok a_good_log_passes 1 "$(bugs | grep -c '^OK: 1 rows')"
ok the_month_is_counted "2026-12 1 0 1 0 1" "$(bugs | grep '^2026-12' | xargs)"
echo '| ✅ | **It broke** | 2026-12-02 | fixed |' >> "$B/docs/backlog.md"
ok a_fix_with_no_row_fails 1 "$(bugs | grep -c '^FAIL: 1 bug(s) newly Fixed')"
echo "$row" >> "$B/docs/bugs-that-got-through.md"
ok a_fix_with_its_row_passes 1 "$(bugs | grep -c '^OK: 2 rows')"
git -C "$B" add -A; git -C "$B" commit -qm two; sed -i.bak 's/| fixed |/| fixed, and how |/' "$B/docs/backlog.md"
ok rewording_an_old_fix_needs_no_row 1 "$(bugs | grep -c '^OK: 2 rows')"
echo '| ✅ | A tidy-up (not a bug) | 2026-12-02 | done |' >> "$B/docs/backlog.md"
ok a_chore_needs_no_row 1 "$(bugs | grep -c '^OK: 2 rows')"
for wrong in 'yesterday | user | silent | 3 | x | y' '2026-12-01 | nobody | silent | 3 | x | y' '2026-12-01 | user | odd | 3 | x | y' '2026-12-01 | user | silent | a week | x | y' '2026-12-01 | user | silent | 3 | x |'; do
  printf '%s\n| %s |\n' "$row" "${wrong/yesterday/2026-13-45x}" > "$B/docs/bugs-that-got-through.md"
  bugs >/dev/null; ok "a_bad_row_fails: ${wrong:0:42}" 1 "$?"
done

# ── check-guesses.sh ──
G="$T/guess"; git init -q -b main "$G"; mkdir -p "$G"/{scripts,docs}; cp "$ROOT/scripts/check-guesses.sh" "$G/scripts/"
git -C "$G" config user.email t@example.com; git -C "$G" config user.name t
GQ="$G/docs/questions-for-tara.md"
printf '**1. Old?**\n*Default: yes. Status: open.*\n\n**2. Live?**\n*Default: yes. Built that way. Status: open.*\n\n**3. Done?**\n*Default: yes. Built.*\n*ANSWERED 2026-12-01.*\n' > "$GQ"
git -C "$G" add -A; git -C "$G" commit -qm one
guess() { SINCE=main bash "$G/scripts/check-guesses.sh" "$@" 2>&1; }
ok only_a_live_unanswered_guess_is_listed "  - question 2. Live?" "$(guess)"
printf '\n**4. New?**\n*Default: no. Status: open.*\n' >> "$GQ"
ok a_new_question_needs_an_example 1 "$(guess --check | grep -c '^FAIL: question 4 ')"
printf '\n**5. Next?**\n*Default: no. Example: a 2.0 player gets in. Status: open.*\n' >> "$GQ"
ok each_question_needs_its_own 1 "$(guess --check | grep -c '^FAIL: question 4 in')"
sed -i.bak 's/Default: no. Status/Default: no. Example: a child of 6. Status/' "$GQ"
ok with_examples_it_passes 1 "$(guess --check | grep -c '^OK')"

# ── check-refusal-codes.sh: a new refusal the released app cannot explain ──
R="$T/ref"; git init -q -b main "$R"; mkdir -p "$R"/{scripts,web,FXETennis,supabase/migrations}
git -C "$R" config user.email t@example.com; git -C "$R" config user.name t
cp "$ROOT/scripts/check-refusal-codes.sh" "$R/scripts/"; : > "$R/scripts/refusals-without-words.txt"
fn() { printf "create or replace function public.%s(p uuid) returns void language plpgsql as \$\$ begin raise exception '%s'; end \$\$;\n" "$1" "$2"; }
fn sign_up is_full > "$R/supabase/migrations/1.sql"
echo 'rpc("sign_up"); words = ["is_full": "Full."]' > "$R/FXETennis/a.swift"
git -C "$R" add -A; git -C "$R" commit -qm one; git -C "$R" tag v1.0.0-1
ref() { TAG=v1.0.0-1 bash "$R/scripts/check-refusal-codes.sh" 2>&1; }
ok a_known_refusal_passes 1 "$(ref | grep -c '^OK: 1 refusals')"
fn sign_up not_today > "$R/supabase/migrations/2.sql"
ok a_refusal_with_no_words_fails 1 "$(ref | grep -c '^FAIL: the server can refuse with not_today')"
echo 'words = ["is_full": "Full.", "not_today": "Not today."]; rpc("sign_up")' > "$R/FXETennis/a.swift"
ok words_only_in_the_next_app_fail 1 "$(ref | grep -c '^FAIL: not_today is new since v1.0.0-1')"
echo 'not_today the switch is off' > "$R/scripts/refusals-without-words.txt"
ok a_reason_passes 1 "$(ref | grep -c '^OK')"
# The bug this check was made for: both refusals of 2026-11-06 came from a
# trigger, which no app names. Copied from 20261105000002, cut short.
: > "$R/scripts/refusals-without-words.txt"
echo "create or replace function public.guard_clinic_level()
returns trigger language plpgsql security definer as \$\$ begin raise exception 'level_approval_required'; end \$\$;" > "$R/supabase/migrations/2.sql"
echo 'words = ["is_full": "Full.", "level_approval_required": "Ask Tara."]; rpc("sign_up")' > "$R/FXETennis/a.swift"
ok a_new_refusal_from_a_trigger_fails 1 "$(ref | grep -c '^FAIL: level_approval_required is new since v1.0.0-1')"
# And one raised two calls down: the app names sign_up, which calls check_it.
echo "create or replace function public.check_it() returns void language plpgsql as \$\$ begin raise exception 'too_late'; end \$\$;
create or replace function public.sign_up(p uuid) returns void language plpgsql as \$\$ begin perform check_it(); raise exception 'is_full'; end \$\$;" > "$R/supabase/migrations/2.sql"
echo 'words = ["is_full": "Full.", "too_late": "Too late."]; rpc("sign_up")' > "$R/FXETennis/a.swift"
ok a_new_refusal_two_calls_down_fails 1 "$(ref | grep -c '^FAIL: too_late is new since v1.0.0-1')"
# A trigger's name reused later for a plain function no app calls: not met.
echo "create or replace function public.guard() returns trigger language plpgsql as \$\$ begin raise exception 'is_full'; end \$\$;" > "$R/supabase/migrations/2.sql"
{ fn sign_up is_full; fn guard too_late; } > "$R/supabase/migrations/3.sql"
ok a_trigger_no_more_is_not_met 1 "$(ref | grep -c '^OK')"
rm "$R/supabase/migrations/3.sql"
echo 'not_today the switch is off' > "$R/scripts/refusals-without-words.txt"
fn sign_up is_full > "$R/supabase/migrations/2.sql"
ok a_reason_no_longer_needed_is_said 1 "$(ref | grep -c '^note: .*lists not_today')"

# 2026-12-28: words on Tara's page answered for the members' site too.
mkdir -p "$R/web/play"; fn leave_it not_in_line > "$R/supabase/migrations/2.sql"; : > "$R/scripts/refusals-without-words.txt"
echo 'rpc("leave_it"); if (m === "not_in_line") say("Gone.")' > "$R/web/helpers.js"; echo 'rpc("leave_it")' > "$R/web/play/play.js"
ok words_on_one_page_do_not_answer_for_another 1 "$(ref | grep -c "^FAIL: the members' site can be refused with not_in_line (leave_it)")"
ok and_the_page_with_words_is_fine 0 "$(ref | grep -c "Tara's page can")"
echo 'play:not_in_line nobody meets it' > "$R/scripts/refusals-without-words.txt"
ok a_reason_for_one_page_passes 1 "$(ref | grep -c '^OK')"
: > "$R/scripts/refusals-without-words.txt"; echo 'rpc("leave_it") // not_in_line is said above' > "$R/web/play/play.js"
ok a_comment_is_not_words 1 "$(ref | grep -c "^FAIL: the members' site can be refused with not_in_line")"
{ fn leave_it not_in_line; echo 'create or replace function public.tidy_up() returns void language plpgsql as $$ begin perform public.leave_it(); end; $$;'; } > "$R/supabase/migrations/2.sql"; echo 'rpc("tidy_up")' > "$R/web/play/play.js"
ok a_refusal_from_inside_another_function_counts 1 "$(ref | grep -c "^FAIL: the members' site can be refused with not_in_line (leave_it)")"
echo 'rpc("leave_it"); if (m.includes("not_in_line")) say("Gone.")' > "$R/web/play/play.js"
ok matching_part_of_a_word_fails 1 "$(ref | grep -c '^FAIL: matched as part of a word.*web/play/play.js:1')"
# The shapes a reviewer slipped past it on 2026-12-28.
for line in 'body.contains("not_in_line")' 'String(describing: error).contains("not_in_line")' 'CODES.some((c) => m.includes(c)); "not_in_line"' 'm.indexOf("not_in_line") >= 0' '/not_in_line/.test(m)' '["not_in_line"].contains(where: { m.contains($0) })'; do
  echo "rpc(\"leave_it\"); if ($line) say(\"Gone.\")" > "$R/web/play/play.js"
  ok "so_does: ${line:0:44}" 1 "$(ref | grep -c '^FAIL: matched as part of a word.*web/play/play.js:1')"; done
echo 'rpc("leave_it"); if (says(m, "not_in_line") || ["PGRST000"].includes(code) || taken.contains($0)) say("Gone.")' > "$R/web/play/play.js"
ok a_list_asked_for_a_whole_code_passes 1 "$(ref | grep -c '^OK')"

# ── check-quiet-errors.sh ──
Q="$T/quiet"; git init -q -b main "$Q"; mkdir -p "$Q"/{scripts,web,FXETennis}; cp "$ROOT/scripts/check-quiet-errors.sh" "$Q/scripts/"
quiet() { bash "$Q/scripts/check-quiet-errors.sh" 2>&1; }
echo 'let a = try? f()' > "$Q/FXETennis/a.swift"; quiet --update >/dev/null; bash "$Q/scripts/check-quiet-errors.sh" --update >/dev/null
ok known_quiet_lines_pass 1 "$(quiet | grep -c '^OK: 1 known')"
echo 'let b = try? g()  // quiet: only a cache' >> "$Q/FXETennis/a.swift"
ok a_reason_on_the_line_passes 1 "$(quiet | grep -c '^OK: 1 known')"
echo 'x().catch(() => {});' > "$Q/web/a.js"
ok a_new_swallowed_error_fails 1 "$(quiet | grep -c '^FAIL: web/a.js has 1')"
echo 'try { y() } catch (e) {}' > "$Q/web/a.js"
ok an_empty_catch_fails 1 "$(quiet | grep -c '^FAIL: web/a.js has 1')"
for line in 'return r.data ?? [];' 'if (error) return [];' 'q.then(({ data }) => data)' 'n = typeof r.data === "number" ? 1 : 3; r.data === null ? 0 : 3;' 'return error ? false : data;' 'const { data: hours } = await sb.rpc("x");' 'return error ? [] : data || [];' 'const { count } = await sb.from("n").select();'; do echo "$line" > "$Q/web/a.js"
  ok "an_answer_without_its_error_fails: ${line:0:24}" 1 "$(quiet | grep -c '^FAIL: web/a.js has 1')"; done
echo 'const [a, b] = await Promise.all([one(), two()]); if (a.error) throw a.error; show(a.data || [], b.data || []);' > "$Q/web/a.js"
ok one_of_two_answers_without_its_error_fails 1 "$(quiet | grep -c '^FAIL: web/a.js has 1')"
for line in 'if (a.error || b.error) return; show(a.data || [], b.data || []);' 'const { data, error } = await sb.rpc("x");' 'const { data: { user }, error: uErr } = await sb.auth.getUser();' 'return error ? null : data; // quiet: null is "not known"'; do echo "$line" > "$Q/web/a.js"
  ok "one_with_its_error_passes: ${line:0:24}" 1 "$(quiet | grep -c '^OK: 1 known')"; done
rm "$Q/web/a.js"; echo 'q.limit(12)' > "$Q/FXETennis/b.swift"
ok a_fixed_cut_fails 1 "$(quiet | grep -c '^FAIL: FXETennis/b.swift has 1')"
# The bugs themselves, copied from the lines their fixes took out: the twelve
# clinics (1bb8e64), the wiped note (8a59356), the wiped rounds (c6fc327).
while IFS= read -r line; do rm -f "$Q/FXETennis/b.swift" "$Q/web/b.js"
  case "$line" in *const*) f=web/b.js ;; *) f=FXETennis/b.swift ;; esac; printf '%s\n' "$line" > "$Q/$f"
  ok "a_real_one_fails: ${line:0:40}" 1 "$(quiet | grep -c "^FAIL: $f has 1")"
done <<'LINES'
let soon = clinics.filter { $0.endsAt >= .now }.prefix(12)
note = (try? await AdminRepository.playerNote(player.id)) ?? ""
do { items = try await load() } catch { items = [] }
do { return try await load() } catch { return [] }
do { n = try await load() } catch { n = 3 }
const { data: c } = await sb.from("clinics_admin").select("*").eq("id", id).single();
LINES
rm -f "$Q/FXETennis/b.swift" "$Q/web/b.js"

# ── check-functions-deployed.sh: a merged function nobody deployed ──
D="$T/dep"; git init -q -b main "$D"; mkdir -p "$D/scripts" "$D"/supabase/functions/{one,_shared}
git -C "$D" config user.email t@example.com; git -C "$D" config user.name t
cp "$ROOT/scripts/check-functions-deployed.sh" "$D/scripts/"
echo 'import { x } from "../_shared/x.ts";' > "$D/supabase/functions/one/index.ts"; echo 1 > "$D/supabase/functions/_shared/x.ts"
git -C "$D" add -A; GIT_COMMITTER_DATE='2026-01-02T00:00:00Z' git -C "$D" commit -qm one
dep() { echo "$1" > "$T/fns.json"; FXE_MAIN_REF=main FUNCTIONS_JSON="$T/fns.json" bash "$D/scripts/check-functions-deployed.sh" 2>&1; }
ok a_fresh_deploy_passes 1 "$(dep '[{"slug":"one","updated_at":1767484800000}]' | grep -c 'all 1 edge functions')"
ok an_old_deploy_is_named 1 "$(dep '[{"slug":"one","updated_at":1735689600000}]' | grep -c 'OLD ON HOSTED: one')"
ok a_missing_one_is_named 1 "$(dep '[{"slug":"two","updated_at":1767484800000}]' | grep -c 'NOT DEPLOYED: one')"
ok no_answer_is_not_a_pass 1 "$(dep '' | grep -c 'could not read')"
echo 2 > "$D/supabase/functions/_shared/x.ts"; GIT_COMMITTER_DATE='2026-02-02T00:00:00Z' git -C "$D" commit -qam two
ok a_newer_shared_file_is_said 1 "$(dep '[{"slug":"one","updated_at":1767484800000}]' | grep -c 'maybe old: one (x.ts')"

# ── hosted-smoke.sh: no answer is asked again, a wrong answer is not ──
cat > "$T/hosted.py" <<'PY'
import http.server, sys
odd, times = sys.argv[1], int(sys.argv[2]); left = [times]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def go(self):
        self.rfile.read(int(self.headers.get("content-length") or 0)); p = self.path; code, body = 401, b"{}"
        if "Profile" in str(self.headers): code = 406
        if p.endswith("/stripe-webhook"): code, body = 400, b"bad_signature"
        if "/calendar-feed" in p or "zz_no_such_table" in p: code, body = 404, b""
        if p.endswith("/app-visit"): code, body = 405, b""
        if self.command == "OPTIONS": code = 200
        if odd.split(":")[0] in p and left[0]: left[0] -= 1; code = int(odd.split(":")[1])
        self.send_response(code); self.send_header("access-control-allow-origin", "*"); self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)
    do_GET = do_POST = do_OPTIONS = go
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); print(s.server_port, flush=True); s.serve_forever()
PY
printf 'accept_waiver\t{}\n' > "$T/one.txt"
smoke() { # path:code, how many times it answers so
  python3 "$T/hosted.py" "$1" "$2" > "$T/port" & local srv=$!; until [ -s "$T/port" ]; do sleep 0.1; done
  SUPABASE_URL="http://127.0.0.1:$(cat "$T/port")" SMOKE_RELATIONS=clinics SMOKE_FUNCTIONS="$T/one.txt" bash "$ROOT/scripts/hosted-smoke.sh" 2>/dev/null | grep -vE '^(closed|cors) ' | tr -s ' ' | cut -d' ' -f1-4
  kill "$srv"; wait "$srv" 2>/dev/null; rm "$T/port"; }
ok one_dropped_answer_is_asked_again checked "$(smoke rpc/accept_waiver:503 1 | cut -d" " -f1)"
ok one_that_never_answers_fails 1 "$(smoke rpc/accept_waiver:503 99 | grep -c '^ODD rpc accept_waiver 503')"
ok a_key_that_does_not_work_stops_it FAIL: "$(smoke zz_no_such_table:401 1 | cut -d" " -f1)"
ok an_open_door_is_not_asked_again 1 "$(smoke /clinics:200 1 | grep -c '^OPEN relation clinics 200')"

# ── check-hosted-grants.sh: a grant on production that no migration wrote ──
G="$T/grants"; mkdir -p "$G/scripts" "$G/tests"; cp "$ROOT/scripts/check-hosted-grants.sh" "$ROOT/scripts/grants-snapshot.sql" "$G/scripts/"
printf 'func a() authenticated EXECUTE\ntable news authenticated SELECT\n' > "$G/tests/grants-baseline.txt"
echo 'cat "$ROWS"; exit "${READ:-0}"' > "$G/scripts/hosted-read.sh"
grants() { printf '%s\n' "$@" | sed 's/.*/{"line": "&"}/' > "$G/rows"; ROWS="$G/rows" bash "$G/scripts/check-hosted-grants.sh" > "$G/out" 2>&1; echo $?; }
SAME=("table news authenticated SELECT" "func a() authenticated EXECUTE")
ok the_same_grants_pass 0 "$(grants "${SAME[@]}")"
# The one found on 2026-11-14: a write on news_reads that nobody had written.
ok a_grant_only_production_has_fails 1 "$(grants "${SAME[@]}" "table news_reads authenticated DELETE")"
ok and_it_is_named 1 "$(grep -c '+ table news_reads authenticated DELETE' "$G/out")"
ok a_grant_not_pushed_yet_is_said "0 1" "$(grants "${SAME[0]}") $(grep -c -- '- func a() authenticated EXECUTE' "$G/out")"
: > "$G/rows"; ROWS="$G/rows" bash "$G/scripts/check-hosted-grants.sh" >/dev/null 2>&1; ok an_empty_answer_is_not_a_pass 2 $?
printf '{"line": "%s"}\n' "${SAME[@]}" > "$G/rows"; READ=1 ROWS="$G/rows" bash "$G/scripts/check-hosted-grants.sh" >/dev/null 2>&1; ok a_failed_read_is_not_a_pass 2 $?
# ── check-ios26-tested.sh: iOS 26 is off pull requests ──
I="$T/ios26"; git init -q -b main "$I"; mkdir -p "$I/scripts" "$I/FXETennis" "$T/ibin"
git -C "$I" config user.email t@example.com; git -C "$I" config user.name t
cp "$ROOT"/scripts/{check-ios26-tested,app-fingerprint}.sh "$I/scripts/"
echo 'let a = 1' > "$I/FXETennis/a.swift"; echo 'let b = 1' > "$I/FXETennis/b.swift"; echo 'name: x' > "$I/project.yml"
git -C "$I" add -A; git -C "$I" commit -qm one; git -C "$I" tag v1.0.0-1
fp=$(bash "$I/scripts/app-fingerprint.sh")
# A Mac and GitHub sort file names differently (a tag that had passed was told
# NO, 2027-01-01). This sort puts them backwards unless it is told LC_ALL=C.
mkdir -p "$I/sortbin"
printf '#!/bin/bash\n[ "${LC_ALL:-}" = C ] && exec /usr/bin/sort "$@"\nexec /usr/bin/sort -r "$@"\n' > "$I/sortbin/sort"; chmod +x "$I/sortbin/sort"
ok fingerprint_is_the_same_on_every_machine "$fp" "$(env -u LC_ALL PATH="$I/sortbin:$PATH" bash "$I/scripts/app-fingerprint.sh")"
# Answers like GitHub: one stored artifact, filtered by the name asked for.
cat > "$T/ibin/gh" <<'SH'
#!/bin/bash
[ -n "$GH_DOWN" ] && exit 1
case "$2" in *"name=$GREEN&"*) ;; *) exit 0 ;; esac
printf '{"artifacts":[{"expired":%s,"workflow_run":{"id":7,"repository_id":1,"head_repository_id":%s}}]}' "${EXPIRED:-false}" "${FROM:-1}" | jq -r "$4"
SH
chmod +x "$T/ibin/gh"
tested() { local out; out=$(env PATH="$T/ibin:$PATH" "$@" 2>&1); echo "$? ${out%%:*}"; }
C="$I/scripts/check-ios26-tested.sh"
ok a_green_run_of_this_code_is_a_yes "0 YES" "$(tested GREEN="ios26-green-$fp" bash "$C" v1.0.0-1)"
ok a_green_run_of_other_code_is_a_no "1 NO" "$(tested GREEN=ios26-green-0123456789abcdef bash "$C" v1.0.0-1)"
ok a_forks_green_run_does_not_count "1 NO" "$(tested GREEN="ios26-green-$fp" FROM=2 bash "$C" v1.0.0-1)"
ok an_expired_one_does_not_count "1 NO" "$(tested GREEN="ios26-green-$fp" EXPIRED=true bash "$C" v1.0.0-1)"
ok github_not_answering_is_not_a_yes 2 "$(tested GH_DOWN=1 bash "$C" v1.0.0-1 | cut -d' ' -f1)"
ok an_unknown_tag_is_not_a_yes 2 "$(tested GREEN="ios26-green-$fp" bash "$C" v9 | cut -d' ' -f1)"
echo 'let a = 2' > "$I/FXETennis/a.swift"
ok a_change_since_is_a_no "1 NO" "$(tested GREEN="ios26-green-$fp" bash "$C")"
ok the_tag_is_read_not_the_folder "0 YES" "$(tested GREEN="ios26-green-$fp" bash "$C" v1.0.0-1)"

# A pull request may change the test script itself, so its green is no record.
ok only_main_and_tags_write_the_record "github.ref == 'refs/heads/main' || startsWith(github.ref, 'refs/tags/v')" \
  "$(sed -n '/name: Record that it passed/{n;s/^ *if: //p;}' "$ROOT/.github/workflows/ios-26.yml")"

# An iPhone run never crosses New York midnight: its data is dated the day it
# starts (2026-12-30: reset at 22:47, two tests skipped at midnight).
eval "$(sed -n '/^minutes_past_midnight() {/,/^}/p' "$ROOT/scripts/ci-ui-tests.sh")"
ok a_run_at_2247_waits_past_midnight 75 "$(minutes_past_midnight 22 47)"
ok a_run_at_2357_waits_past_midnight 5 "$(minutes_past_midnight 23 57)"
ok a_run_at_2229_has_time_to_finish 0 "$(minutes_past_midnight 22 29)"
ok a_run_just_after_midnight_starts 0 "$(minutes_past_midnight 0 2)"
ok a_morning_run_starts 0 "$(minutes_past_midnight 8 9)"

# Password saving is turned off on the test phone even when iOS writes its
# settings late (LATE) or undoes the change once (UNDO); one that never
# writes them is reported as still on, never as off (2026-12-31).
P="$T/phone"; mkdir -p "$P/bin"
eval "$(sed -n '/^NO_SAVING_KEY=/p;/^phone_settings() {/,/^}/p;/^password_saving_off() {/p;/^start_phone() {/,/^}/p' "$ROOT/scripts/ci-ui-tests.sh")"
cat > "$P/bin/xcrun" <<'SH'
#!/bin/bash
[ "$2" = bootstatus ] || exit 0
echo x >> "$HOME/boots"; n=$(wc -l < "$HOME/boots")
[ "$n" -eq 1 ] && [ -z "$LATE$NEVER" ] && echo true > "$HOME/settings"
[ "$n" -eq 2 ] && [ -n "$UNDO" ] && echo true > "$HOME/settings"
exit 0
SH
printf '#!/bin/bash\n[ -n "$LATE" ] && [ ! -f "$HOME/settings" ] && echo true > "$HOME/settings"; exit 0\n' > "$P/bin/sleep"
printf '#!/bin/bash\nf="${@: -1}"; [ -f "$f" ] || exit 1\nif [ "$1" = -replace ]; then echo false > "$f"; else cat "$f"; fi\n' > "$P/bin/plutil"
chmod +x "$P/bin/"*
saving() ( export HOME="$P/$1" PATH="$P/bin:$PATH"; shift; mkdir -p "$HOME"; [ $# -gt 0 ] && export "$@"
  phone_settings() { echo "$HOME/settings"; }
  start_phone u >/dev/null 2>&1; r=$?; password_saving_off u && echo "$r off" || echo "$r on" )
ok password_saving_is_turned_off "0 off" "$(saving a)"
ok a_settings_file_written_late_is_waited_for "0 off" "$(saving b LATE=1)"
ok a_change_ios_undid_is_made_again "0 off" "$(saving c UNDO=1)"
ok no_settings_file_is_never_called_off "0 on" "$(saving d NEVER=1)"

if [ "$FAIL" = 0 ]; then echo "scripts: all pass"; else echo "scripts: FAILURES"; fi
exit $FAIL
