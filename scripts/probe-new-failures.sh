#!/bin/bash
# probe-new-failures.sh RUN_OUTPUT [KNOWN]
#   KNOWN defaults to scripts/probe-known-local-failures.txt.
#
# Reads the saved output of tests/run-probes.sh and prints every red line that
# is not in KNOWN, as "probe :: line" (spaces squeezed). Every line the runner
# prints under a FAIL or ERROR probe counts, whole: a SQL row with its
# expected and actual values, a psql error, a race probe's own FAIL line. A
# probe red with nothing under it is "probe :: FAIL"; one that ran no checks,
# "probe :: EMPTY". Exit 1 if anything new is red; exit 2 if the file is not
# a finished run (no TOTAL line).
#
# Why (2026-12-11): some rows are red on the shared local database for old
# reasons. Twice a NEW pro_role row was read as "the known pro_role failure",
# and a new privilege leak would land inside a grants row already red. So
# whole lines are compared, actual values included, never probe names.
set -uo pipefail
RUN=${1:?usage: probe-new-failures.sh RUN_OUTPUT [KNOWN]}
KNOWN=${2:-$(dirname "$0")/probe-known-local-failures.txt}
[ -r "$RUN" ] || { echo "Cannot read $RUN"; exit 2; }
[ -r "$KNOWN" ] || { echo "Cannot read $KNOWN"; exit 2; }
grep -q '^TOTAL:' "$RUN" || { echo "$RUN is not a finished probe run (no TOTAL line)"; exit 2; }
got=$(awk '
  function flush() { if (p != "" && !seen) print p " :: FAIL"; p = ""; seen = 0 }
  /^  (FAIL|ERROR) / { flush(); p = $2; next }
  /^  EMPTY / { flush(); print $2 " :: EMPTY"; next }
  /^  ok / || /^TOTAL:/ || /^════/ { flush(); next }
  p != "" && /^          / { line = $0; gsub(/[ \t]+/, " ", line); sub(/^ /, "", line); sub(/ $/, "", line)
                             if (line != "") { print p " :: " line; seen = 1 } }
  END { flush() }' "$RUN" | sort -u)
# A known line ending in " *" matches by prefix: only for a row whose actual
# value moves with leftover local rows, and the file says why.
new=$(printf '%s\n' "$got" | sed '/^$/d' | awk -v known="$KNOWN" '
  BEGIN { while ((getline k < known) > 0) { sub(/[ \t]+$/, "", k); if (k == "" || k ~ /^#/) continue
            if (k ~ / \*$/) pre[substr(k, 1, length(k) - 1)] = 1; else exact[k] = 1 } }
  { if ($0 in exact) next; for (q in pre) if (index($0, q) == 1) next; print }')
if [ -n "$new" ]; then echo "New red lines:"; echo "$new"; exit 1; fi
echo "No new red lines ($(printf '%s\n' "$got" | sed '/^$/d' | wc -l | tr -d ' ') known)."
