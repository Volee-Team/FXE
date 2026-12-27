#!/bin/bash
# production-issues.sh <file>: one GitHub issue per line of
# check-production-health.sh (key|title|detail). A problem already open, or
# closed by a person, is not reported again while it lasts; one that is gone is
# closed and renamed "(settled)", so it is reported again if it comes back.
# Used by production-watch.yml; tests/scripts-selftest.sh runs it with a fake gh.
set -euo pipefail
problems=$1
gh label create production --color B3261E --description "Something went wrong for real users" --force >/dev/null
known=$(gh issue list --state all --label production --limit 200 --json number,state,title -q '.[] | "\(.number)|\(.state)|\(.title)"')
titles=$(cut -d'|' -f3- <<< "$known")
now=$(cut -d'|' -f2 "$problems")
while IFS='|' read -r key title detail; do
  [ -n "$key" ] || continue
  grep -qxF "$title" <<< "$titles" && continue   # open, or closed by a person
  gh issue create --label production --assignee Alex-Epstein --title "$title" --body "$detail.

What to look at: \`scripts/check-production-health.sh\` says what \`$key\` means. Read the rows with \`scripts/hosted-read.sh\`; this issue is public, so keep names and ids out of it.

This job closes the issue once the problem is gone. Close it yourself and it stays quiet until the problem has gone and come back."
done < "$problems"
while IFS='|' read -r number state title; do
  case "$title" in ""|*" (settled)") continue ;; esac
  grep -qxF "$title" <<< "$now" && continue
  # Closed ones too: one closed by a person would otherwise hide the same
  # problem for good when it comes back.
  gh issue edit "$number" --title "$title (settled)"
  if [ "$state" = OPEN ]; then gh issue close "$number" --comment "This is no longer happening."; fi
done <<< "$known"
