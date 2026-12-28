#!/bin/bash
# production-issues.sh <file> [label] [script]: one GitHub issue per line of
# check-production-health.sh, or of the script named (key|title|detail). A problem already open, or
# closed by a person, is not reported again while it lasts; one that is gone is
# closed and renamed "(settled)", so it is reported again if it comes back.
# When its number grows, the issue gets a comment and opens again: a charge held
# for Tara keeps "never finished" open for days, and the next one must be heard.
# Used by production-watch.yml and main-watch.yml; tests/scripts-selftest.sh runs it with a fake gh.
set -euo pipefail
problems=$1 label=${2:-production} script=${3:-check-production-health.sh}
case "$label" in
  production) says="Something went wrong for real users"; how="Read the rows with \`scripts/hosted-read.sh\`; this issue is public, so keep names and ids out of it." ;;
  *) says="A check is failing on main"; how="Open the run and read the failed job. No merge goes through until this is closed (\`.claude/hooks/gate.sh\`)." ;;
esac
gh label create "$label" --color B3261E --description "$says" --force >/dev/null
known=$(gh issue list --state all --label "$label" --limit 1000 --json number,state,title,body -q '.[] | "\(.number)|\(.state)|\([.body|scan("^[0-9]+")][0] // "0")|\(.title)"')
now=$(cut -d'|' -f2 "$problems")
while IFS='|' read -r key title detail; do
  [ -n "$key" ] || continue
  IFS='|' read -r number state was _ <<< "$(awk -F'|' -v t="$title" '$4 == t' <<< "$known" | head -1)"
  if [ -n "$number" ]; then   # open, or closed by a person
    if [ "${detail%% *}" -gt "$was" ]; then
      gh issue edit "$number" --body "$detail."
      gh issue comment "$number" --body "Now $detail."
      if [ "$state" = CLOSED ]; then gh issue reopen "$number"; fi
    elif [ "${detail%% *}" -lt "$was" ]; then   # so the next rise is heard
      gh issue edit "$number" --body "$detail."
    fi
    continue
  fi
  gh issue create --label "$label" --assignee Alex-Epstein --title "$title" --body "$detail.

What to look at: \`scripts/$script\` says what \`$key\` means. $how

This job closes the issue once the problem is gone. Close it yourself and it stays quiet until the problem has gone and come back."
done < "$problems"
while IFS='|' read -r number state _ title; do
  case "$title" in ""|*" (settled)") continue ;; esac
  grep -qxF "$title" <<< "$now" && continue
  # Closed ones too: one closed by a person would otherwise hide the same
  # problem for good when it comes back.
  gh issue edit "$number" --title "$title (settled)"
  if [ "$state" = OPEN ]; then gh issue close "$number" --comment "This is no longer happening."; fi
done <<< "$known"
