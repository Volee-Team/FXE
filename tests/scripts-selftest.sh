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
  "issue list") cat "$GH_KNOWN" ;;
  "label create") ;;
  "issue create") while [ "$1" != --title ]; do shift; done; echo "create:$2" ;;
  "issue edit") [ "$4" = --body ] && echo "now:$3" || echo "rename:$3:$5" ;;
  "issue comment") echo "comment:$3" ;;
  "issue reopen") echo "reopen:$3" ;;
  "issue close") echo "close:$3" ;;
  *) echo "unexpected: $*"; exit 1 ;;
esac
SH
chmod +x "$T/prod/bin/gh"
prod() { printf '%s' "$1" > "$T/prod/known"; printf '%s' "$2" > "$T/prod/problems"
  GH_KNOWN="$T/prod/known" PATH="$T/prod/bin:$PATH" bash "$ROOT/scripts/production-issues.sh" "$T/prod/problems" 2>&1 | paste -sd' ' -; }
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
fn sign_up is_full > "$R/supabase/migrations/2.sql"
ok a_reason_no_longer_needed_is_said 1 "$(ref | grep -c '^note: .*lists not_today')"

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
rm "$Q/web/a.js"; echo 'q.limit(12)' > "$Q/FXETennis/b.swift"
ok a_fixed_cut_fails 1 "$(quiet | grep -c '^FAIL: FXETennis/b.swift has 1')"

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

# ── check-ios26-tested.sh and ios26-issue.sh: iOS 26 is off pull requests ──
I="$T/ios26"; git init -q -b main "$I"; mkdir -p "$I/scripts" "$I/FXETennis" "$T/ibin"
git -C "$I" config user.email t@example.com; git -C "$I" config user.name t
cp "$ROOT"/scripts/{check-ios26-tested,app-fingerprint}.sh "$I/scripts/"
echo 'let a = 1' > "$I/FXETennis/a.swift"; echo 'name: x' > "$I/project.yml"
git -C "$I" add -A; git -C "$I" commit -qm one; git -C "$I" tag v1.0.0-1
fp=$(bash "$I/scripts/app-fingerprint.sh")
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

cat > "$T/ibin/gh" <<'SH'
#!/bin/bash
[ "$2" = list ] && { echo "$OPEN"; exit 0; }
echo "gh-$2"
SH
told() { env PATH="$T/ibin:$PATH" WHAT="${W:-main}" RUN_URL=u FIRST_TRY="$1" ASKED="$2" TESTS="$3" OPEN="$4" bash "$ROOT/scripts/ios26-issue.sh" | head -1; }
ok a_red_night_opens_an_issue gh-create "$(told true success failure '')"
ok a_second_red_night_comments gh-comment "$(told true success failure 5)"
ok a_green_night_closes_it gh-close "$(told true success success 5)"
ok a_green_tag_leaves_mains_issue "Green on iOS 26." "$(W=v1.0.0-1 told false success success 5)"
ok no_mac_waits_for_the_second_try "No result (most likely no free Mac). The second run tonight tries again." "$(told true success cancelled '')"
ok no_mac_twice_is_said gh-create "$(told false success cancelled '')"
ok tests_skipped_for_want_of_an_answer_are_said gh-create "$(told true failure skipped '')"

if [ "$FAIL" = 0 ]; then echo "scripts: all pass"; else echo "scripts: FAILURES"; fi
exit $FAIL
