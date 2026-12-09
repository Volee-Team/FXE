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
# a caller fails too, so the list only ever shrinks.
#
#   bash scripts/check-rpc-callers.sh
set -u
cd "$(dirname "$0")/.." || exit 2
LIST=scripts/rpc-without-caller.txt
CHECKLIST=docs/launch-checklist.md
bad=0

granted=$(grep -ohE "grant execute on function public\.[a-z_0-9]+\([^)]*\) to [a-z_, ]*authenticated" supabase/migrations/*.sql \
  | sed -E 's/grant execute on function public\.([a-z_0-9]+)\(.*/\1/' | sort -u)
[ -n "$granted" ] || { echo "FAIL: found no granted functions; the pattern no longer matches the migrations"; exit 1; }

has_caller() {
  grep -rqE "[\"']$1[\"']" web --include='*.js' --include='*.html' --exclude-dir=node_modules --exclude-dir=tests \
    || grep -rqE "\"$1\"" FXETennis \
    || grep -rqE "[\"']$1[\"']" supabase/functions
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
  elif [[ "$why" =~ ^[A-J][0-9]+$ ]]; then
    row=$(grep -E "^\| $why \|" "$CHECKLIST")
    if [ -z "$row" ]; then echo "FAIL: $f points at row $why, which is not in $CHECKLIST"; bad=1
    elif echo "$row" | grep -q '| \*\*DONE'; then echo "FAIL: $f points at row $why, which is DONE, and still has no caller"; bad=1; fi
  elif [[ ! "$why" =~ ^internal:\ .+ ]]; then
    echo "FAIL: $f in $LIST needs a row ID or 'internal: why', not '$why'"; bad=1
  fi
done

[ $bad -eq 0 ] && echo "OK: every function a signed-in client may call has a caller or a listed reason ($(echo "$granted" | wc -l | tr -d ' ') checked)."
exit $bad
