#!/bin/bash
# probe-new-failures-selftest.sh: scripts/probe-new-failures.sh on made-up
# run outputs in tests/run-probes.sh's own format, no database. Each case is
# a way a new red line could hide behind one already known (2026-12-11).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/known" <<'K'
# comments and blank lines are skipped

pro_role :: r4_known_row | not_authorized | x | FAIL
grants_are_explicit :: authenticated_selects_only_these_base_tables | accounts | accounts, news_reads | FAIL
pricing_and_revenue :: summary_expected_7200 | 7200 | *
K
FAIL=0
expect() { # name, wanted exit, wanted text, run file
  out=$(bash scripts/probe-new-failures.sh "$4" "$T/known"); code=$?
  if [ "$code" = "$2" ] && grep -qF -- "$3" <<< "$out"; then echo "ok    $1"
  else echo "MISS  $1 (exit $code): $out"; FAIL=1; fi
}
run() { { echo "════ SQL probes ════"; cat; echo ""; echo "TOTAL: 9 checks across 3 probes"; } > "$T/$1"; }

printf '  ok    a (2 checks)\n  FAIL  pro_role\n           r4_known_row   |  not_authorized | x | FAIL\n  FAIL  pricing_and_revenue\n           summary_expected_7200 | 7200 | 15300 | FAIL\n' | run only_known
expect only_known_is_quiet 0 "No new red lines" "$T/only_known"

printf '  FAIL  pro_role\n           r4_known_row | not_authorized | x | FAIL\n           r4_pro_power_only_in_the_declared_functions | | function f | FAIL\n' | run new_row
expect a_new_row_in_a_known_probe 1 "pro_role :: r4_pro_power_only_in_the_declared_functions | | function f | FAIL" "$T/new_row"

printf '  FAIL  grants_are_explicit\n           authenticated_selects_only_these_base_tables | accounts | accounts, news_reads, payments | FAIL\n' | run leak
expect a_new_leak_inside_a_known_row 1 "news_reads, payments" "$T/leak"

printf '  ERROR late_cancellation\n           psql:<stdin>:12: ERROR:  boom\n' | run err
expect an_erroring_probe 1 "late_cancellation :: psql:<stdin>:12: ERROR: boom" "$T/err"

printf '  EMPTY quiet (0 checks ran — probe produced no assertions)\n' | run empty
expect a_probe_with_no_checks 1 "quiet :: EMPTY" "$T/empty"

printf '  FAIL  capacity_race\n          FAIL: capacity 1 clinic ended up with 2 confirmed players\n' | run race
expect a_failing_race_probe 1 "capacity_race :: FAIL: capacity 1 clinic ended up with 2 confirmed players" "$T/race"

printf '  FAIL  bare\n  ok    b (1 checks)\n' | run bare
expect a_red_probe_with_nothing_under_it 1 "bare :: FAIL" "$T/bare"

printf '  ok    a (2 checks)\n  FAIL  pro_role\n' > "$T/cut"
expect a_run_that_stopped_early 2 "not a finished probe run" "$T/cut"
expect a_missing_file 2 "Cannot read" "$T/nothing_here"
exit $FAIL
