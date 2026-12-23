#!/usr/bin/env bash
# check-rpc-callers.sh: every function a signed-in client may call has a
# caller, or is on scripts/rpc-without-caller.txt with a reason.
#
# Earned 2026-12-09. Juniors phase 2 built Elite days on the server
# (admin_set_clinic_program, junior_clinics_for_child) and shipped every
# screen except theirs. The gap was written in docs/web-admin.md and
# docs/architecture.md as "no screen yet", never as a launch-checklist row,
# so the checklist read "phases 1 and 2 done" and Tara found it by asking
# where to post Elite. A server feature with no screen is unfinished work;
# this makes it a row someone owns.
#
# A function listed with a row ID needs that row to exist in
# docs/launch-checklist.md and not be DONE. A listed function that now has
# a caller fails too, and so does one that is gone from the schema, so the
# list only ever shrinks.
#
#   bash scripts/check-rpc-callers.sh
set -u
cd "$(dirname "$0")/.." || exit 2
LIST=scripts/rpc-without-caller.txt
CHECKLIST=docs/launch-checklist.md
bad=0

# Whole migrations, comments dropped, joined onto one line, so a grant
# split over lines, aligned with extra spaces, in capitals, or with an
# argument like numeric(2,1) is still found (review of #191).
# Read in order: a later revoke or drop takes the function off again.
granted=$(sed 's/--.*//' supabase/migrations/*.sql | tr '\n' ' ' | python3 -c "
import re, sys
live = set()
for m in re.finditer(r'\b(grant execute|revoke (?:all|execute)(?: privileges)?|drop function)( on function)?\b([^;]*)', re.sub(r'\s+', ' ', sys.stdin.read()), re.I):
    verb, rest = m[1].lower(), m[3].lower()
    names = re.findall(r'public\.([a-z_0-9]+)\s*\(', rest)
    if verb == 'drop function': live.difference_update(names)
    elif m[2] and re.search(r'\b(to|from) [^;]*\bauthenticated\b', rest):
        (live.update if verb == 'grant execute' else live.difference_update)(names)
print('\n'.join(sorted(live)))")
[ -n "$granted" ] || { echo "FAIL: found no granted functions; the pattern no longer matches the migrations"; exit 1; }

# A call, not a mention: the name passed to rpc(, call(, callRpc( or
# withCount( (web/index.html) in a tracked client file. A comment, a column with the same name or a settings key
# does not count (review of #191).
has_caller() {
  git grep -qE "((rpc|call|callRpc)\([[:space:]]*|withCount\([^\"']*, *)[\"']$1[\"']" -- 'web/*.js' 'web/*.html' 'web/**/*.js' 'web/**/*.html' \
    ':!web/tests' ':!web/vendor' 'FXETennis/**/*.swift' 'supabase/functions/**/*.ts'
}
listed() { grep -E "^$1[[:space:]]" "$LIST" | sed -E "s/^$1[[:space:]]+//"; }

for f in $granted; do
  why=$(listed "$f")
  if has_caller "$f"; then
    [ -n "$why" ] && { echo "FAIL: $f now has a caller; remove it from $LIST"; bad=1; }
    continue
  fi
  if [ -z "$why" ]; then
    echo "FAIL: $f is callable by a signed-in client and nothing calls it. Build its screen, or list it in $LIST with a launch-checklist row (or 'internal: why')."
    bad=1
  elif [[ "$why" =~ ^[A-Z][0-9]+$ ]]; then
    row=$(grep -E "^\| $why \|" "$CHECKLIST")
    if [ -z "$row" ]; then echo "FAIL: $f points at row $why, which is not in $CHECKLIST"; bad=1
    elif echo "$row" | grep -q '| \*\*DONE'; then echo "FAIL: $f points at row $why, which is DONE, and still has no caller"; bad=1; fi
  elif [[ ! "$why" =~ ^internal:\ .+ ]]; then
    echo "FAIL: $f in $LIST needs a row ID or 'internal: why', not '$why'"; bad=1
  fi
done

# A line for a function that is gone, or that no client may call any more.
while read -r f _; do
  grep -qx "$f" <<< "$granted" || { echo "FAIL: $LIST lists $f, which no signed-in client may call any more; remove it"; bad=1; }
done < <(grep -vE '^(#|[[:space:]]*$)' "$LIST")

[ $bad -eq 0 ] && echo "OK: every function a signed-in client may call has a caller or a listed reason ($(echo "$granted" | wc -l | tr -d ' ') checked)."
exit $bad
