#!/bin/bash
# probe-new-failures-selftest.sh: scripts/probe-new-failures.sh on made-up
# run outputs, no database. The case it exists for (2026-12-11): a probe
# with a known red row grows a second red row, and that row must be named.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
printf 'pro_role/r4_known_row\n' > "$T/known"
FAIL=0
expect() { # name, wanted exit, wanted text, run file
  out=$(bash scripts/probe-new-failures.sh "$4" "$T/known"); code=$?
  if [ "$code" = "$2" ] && grep -qF -- "$3" <<< "$out"; then echo "ok    $1"
  else echo "MISS  $1 (exit $code): $out"; FAIL=1; fi
}
cat > "$T/only_known" <<'R'
  ok    account_deletion (18 checks)
  FAIL  pro_role
           r4_known_row                     | not_authorized | x | FAIL
  ok    walk (3 checks)
R
cat > "$T/new_row_same_probe" <<'R'
  FAIL  pro_role
           r4_known_row                     | not_authorized | x | FAIL
           r4_pro_power_only_in_the_declared_functions | | function f | FAIL
  ok    walk (3 checks)
R
cat > "$T/new_error" <<'R'
  ok    a (1 checks)
  ERROR late_cancellation
           psql:<stdin>:12: ERROR:  boom
R
expect only_known_is_quiet 0 "No new red rows (1 known)." "$T/only_known"
expect new_row_in_a_known_probe_is_named 1 "pro_role/r4_pro_power_only_in_the_declared_functions" "$T/new_row_same_probe"
expect an_erroring_probe_is_named 1 "late_cancellation/ERROR" "$T/new_error"
exit $FAIL
