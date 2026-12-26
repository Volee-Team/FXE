#!/bin/bash
# doc-dates-selftest.sh: DOC_DATES=warn softens the date rules and nothing
# else (2026-12-21, audit finding E1). Pull requests run the doc checks in
# warn mode so a passed date cannot block an urgent fix; if warn mode ever
# swallowed a structural failure too, "Docs are consistent" would go green
# on a broken checklist. No database, no network.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAIL=0
# expect NAME WANTED_EXIT WANTED_TEXT [UNWANTED_TEXT] -- COMMAND...
expect() {
  local name=$1 want=$2 text=$3 not=$4; shift 5
  out=$("$@" 2>&1); code=$?
  if [ "$code" = "$want" ] && grep -qF -- "$text" <<< "$out" && { [ -z "$not" ] || ! grep -qF -- "$not" <<< "$out"; }; then
    echo "ok    $name"
  else
    echo "MISS  $name (exit $code, wanted $want): $out"; FAIL=1
  fi
}
list() { # header date, then rows
  { echo "Last full re-derivation: **$1**"; echo; echo "| ID | Item | Owner | Status |"; echo "|---|---|---|---|"; shift; printf '%s\n' "$@"; } > "$T/list.md"
}
echo "Nothing here points at a row." > "$T/steps.md"
CL=(bash scripts/check-launch-checklist.sh "$T/list.md" "$T/steps.md")
OVERDUE='| D4 | Restore drill | [Alex] | **OPEN** due 2026-12-11 |'
NOSTATUS='| A1 | Something | [John] | waiting |'

list 2026-12-10 "$OVERDUE"
expect strict_fails_on_an_overdue_row 1 "FAIL  $T/list.md:5 row D4 was due 2026-12-11" "" -- env TODAY=2026-12-20 "${CL[@]}"
expect warn_passes_an_overdue_row_with_a_warning 0 "::warning title=Doc date overdue::$T/list.md:5 row D4 was due 2026-12-11" "FAIL" -- env TODAY=2026-12-20 DOC_DATES=warn "${CL[@]}"
expect any_other_value_is_strict 1 "row D4 was due" "::warning" -- env TODAY=2026-12-20 DOC_DATES=warning "${CL[@]}"

list 2026-11-01 '| A2 | Fine | [John] | **OPEN** |'
expect strict_fails_a_stale_rederivation 1 "last full re-derivation was 49 days ago" "" -- env TODAY=2026-12-20 "${CL[@]}"
expect warn_passes_a_stale_rederivation 0 "::warning title=Doc date overdue::$T/list.md: last full re-derivation was 49 days ago" "FAIL" -- env TODAY=2026-12-20 DOC_DATES=warn "${CL[@]}"

list 2026-12-10 "$OVERDUE" "$NOSTATUS"
expect warn_still_fails_a_missing_status_word 1 "row A1 status does not start with DONE" "" -- env TODAY=2026-12-20 DOC_DATES=warn "${CL[@]}"
expect warn_still_warns_beside_a_real_failure 1 "::warning title=Doc date overdue::$T/list.md:5 row D4" "" -- env TODAY=2026-12-20 DOC_DATES=warn "${CL[@]}"

list 2026-12-10 '| A3 | Done thing | [John] | **DONE** |'
expect warn_still_fails_a_done_row_without_a_date 1 "row A3 is DONE without a date" "" -- env TODAY=2026-12-20 DOC_DATES=warn "${CL[@]}"

list 2026-12-10 '| A2 | Fine | [John] | **OPEN** due 2026-12-30 |'
expect a_clean_list_passes_strict 0 "1 rows checked, 0 problem(s)." "FAIL" -- env TODAY=2026-12-20 "${CL[@]}"

# The docs audit age, against this repo's own docs/.last-doc-audit: a far
# future TODAY makes it overdue. The rest of check-doc-claims.sh judges the
# real docs, which "Docs are consistent" already requires to pass.
expect claims_strict_fails_an_old_audit 1 "FAIL  docs audit is" "" -- env TODAY=2099-01-01 bash scripts/check-doc-claims.sh
expect claims_warn_passes_an_old_audit 0 "::warning title=Doc date overdue::docs audit is" "FAIL" -- env TODAY=2099-01-01 DOC_DATES=warn bash scripts/check-doc-claims.sh
exit $FAIL
