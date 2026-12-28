#!/bin/bash
# check-bug-log.sh: docs/bugs-that-got-through.md is well formed, and a pull
# request that fixes a bug adds its row. Prints who noticed first, by month:
# the one number that says whether we are getting better (Alex, 2026-12-27).
# SINCE is what to compare with (default origin/main); no such ref, no compare.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
LOG=docs/bugs-that-got-through.md SINCE=${SINCE:-origin/main}
bad=0
rows=$(grep -E '^\| 20[0-9]{2}-' "$LOG")
[ -n "$rows" ] || { echo "FAIL: $LOG has no rows"; exit 1; }
while IFS='|' read -r _ day by kind days what now rest; do
  day=$(xargs <<< "$day") by=$(xargs <<< "$by") kind=$(xargs <<< "$kind") days=$(xargs <<< "$days")
  say() { echo "FAIL: $day: $1"; bad=1; }
  [[ $day =~ ^20[0-9]{2}-[01][0-9]-[0-3][0-9]$ ]] || say "not a date"
  case "$by" in user|team|luck|audit|review|ci|test|watch) ;; *) say "noticed by \"$by\" is not one of user team luck audit review ci test watch" ;; esac
  case "$kind" in silent|requirement|tooling|claim|privacy|version|race|time|logic) ;; *) say "kind \"$kind\" is not on the list" ;; esac
  [[ $days =~ ^([0-9]+|\?)$ ]] || say "days is \"$days\", not a number or ?"
  [ -n "${what// /}" ] && [ -n "${now// /}" ] && [ -z "${rest// /}" ] || say "a row has six cells, all filled"
done <<< "$rows"
# Each bug newly moved to Fixed needs a row here.
if git rev-parse -q --verify "$SINCE" >/dev/null; then
  base=$(git merge-base "$SINCE" HEAD)
  # New rows less removed ones, so rewording an old row is not a new fix.
  grew() { git diff -U0 "$base" -- "$1" | grep -E "^[+-]\| $2" | grep -v '(not a bug)' | awk '/^[+]/ { n++ } /^-/ { n-- } END { print n + 0 }'; }
  fixed=$(grew docs/backlog.md ✅) added=$(grew "$LOG" 20)
  if [ "$fixed" -gt "$added" ]; then
    echo "FAIL: $fixed bug(s) newly Fixed in docs/backlog.md and $added new row(s) in $LOG. Add who noticed each, or write \"(not a bug)\" in a chore's row."; bad=1
  fi
fi
echo "month    bugs  noticed by our checks   by people   by luck   nothing would catch it now"
awk -F'|' '{ gsub(/ /, "", $2); gsub(/ /, "", $3); m = substr($2, 1, 7); n[m]++
    if ($3 == "user" || $3 == "team") p[m]++; else if ($3 == "luck") l[m]++; else c[m]++
    if ($7 ~ /Nothing yet/) z[m]++ }
  END { for (m in n) printf "%s  %4d  %21d %11d %9d %12d\n", m, n[m], c[m], p[m], l[m], z[m] }' <<< "$rows" | sort
[ "$bad" = 0 ] && echo "OK: $(wc -l <<< "$rows" | tr -d ' ') rows"
exit "$bad"
