#!/bin/bash
# check-guesses.sh: rules we built on our own default, that Tara never answered.
#
# The largest group of bugs nothing else can catch: a level gate that refused
# the players it was named for (2026-11-05), members let in after Friday noon
# (11-06), a declined fee that could never be charged because our unconfirmed
# default had become the rule (11-20). Code, tests and reviews all agreed with
# the guess. Two things help:
#   - the guess is said back as a case she can picture, so a wrong one is
#     visible: every NEW open question needs "Example: ..." in its default;
#   - a guess that is live stays in sight until she answers (session-start.sh).
# Prints the live guesses, oldest first. --check fails on a new question with
# no example. SINCE is what to compare with (default origin/main).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
Q=docs/questions-for-tara.md SINCE=${SINCE:-origin/main}
[ "$(grep -c '^\*\*[0-9][0-9]*\. ' "$Q")" -gt 0 ] || { echo "FAIL: found no questions in $Q; the pattern no longer matches"; exit 1; }
if [ "${1:-}" = --check ]; then
  git rev-parse -q --verify "$SINCE" >/dev/null || { echo "FAIL: $SINCE is not here, so new questions cannot be told from old"; exit 1; }
  bare=$(git diff -U0 "$(git merge-base "$SINCE" HEAD)" -- "$Q" | awk '
    /^\+\*\*[0-9]+\. / { q = $0; sub(/^\+\*\*/, "", q); n = q; sub(/\..*/, "", n); ex = 0 }
    /^\+/ && /Example: / { ex = 1 }
    /^\+/ && /Status: open/ && n != "" { if (!ex) print n; n = "" }')
  # A reworded or renumbered old question is not a new one.
  for n in $bare; do git show "$SINCE:$Q" | grep -q "^\*\*$n\. " || new="${new:-} $n"; done
  [ -z "${new:-}" ] || { echo "FAIL: question$new in $Q gives no example. Add one case to the default she can picture: Example: a 2.0 player taps Beginner - 2.5 and gets in."; exit 1; }
  echo "OK: every new question has an example"; exit 0
fi
awk '/^\*\*[0-9]+\. / { q = $0; gsub(/\*\*/, "", q) }
  /Status: open/ && /[Bb]uilt/ { print "  - question " substr(q, 1, 150) }' "$Q"
