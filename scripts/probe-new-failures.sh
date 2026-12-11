#!/bin/bash
# probe-new-failures.sh RUN_OUTPUT [KNOWN]   (KNOWN defaults to scripts/probe-known-local-failures.txt)
#
# Reads the output of tests/run-probes.sh and prints every failing check,
# as probe/check, that is not in KNOWN (one probe/check per line; # comments).
# A probe that errors prints probe/ERROR. Exit 1 if anything new is red.
#
# Why (2026-12-11): pro_role was on the list of probes that fail on the
# shared local database for old reasons, and twice a NEW red row inside it
# was read as "the known one". Compare rows, never probe names.
set -uo pipefail
RUN=${1:?usage: probe-new-failures.sh RUN_OUTPUT [KNOWN]}
KNOWN=${2:-$(dirname "$0")/probe-known-local-failures.txt}
got=$(awk '/^  ERROR /{print $2"/ERROR"; p=""; next}
           /^  FAIL /{p=$2; next}
           /^  ok /{p=""}
           p && /\|/{split($0,a,"|"); gsub(/^ +| +$/,"",a[1]); print p"/"a[1]}' "$RUN" | sort -u)
known=$(grep -v '^#' "$KNOWN" | sed '/^ *$/d' | sort -u)
new=$(comm -23 <(printf '%s\n' "$got" | sed '/^$/d') <(printf '%s\n' "$known" | sed '/^$/d'))
if [ -n "$new" ]; then echo "New red rows:"; echo "$new"; exit 1; fi
echo "No new red rows ($(printf '%s\n' "$got" | sed '/^$/d' | wc -l | tr -d ' ') known)."
