#!/bin/bash
# check-main-runs.sh: which of our workflows are red on main right now?
# One line each, key|title|detail, read by production-issues.sh.
#
# 2026-12-27: the tests on main were red after four merges in a row. GitHub had
# said so each time, in a list that also holds every branch's failures, and
# nobody read it. An alert has to be rare to be read, so this says only what is
# red on main and stays red:
#   - the newest FINISHED run counts, so a red followed by a green says nothing;
#   - a run that only lacked a Mac is started again (three times at most) and
#     is not reported until those are used up.
# RETRY=0 only looks. Needs gh, with actions:write to start a run again.
set -euo pipefail
R=${GH_REPO:-Volee-Team/FXE}
MAX_ATTEMPTS=4
files=$(gh api "repos/$R/actions/workflows?per_page=100" \
  -q '.workflows[] | select(.state == "active" and (.path | startswith(".github/workflows/"))) | [(.path | split("/") | last), .name] | @tsv')
[ -n "$files" ] || { echo "check-main-runs: GitHub listed no workflows" >&2; exit 1; }
while IFS=$'\t' read -r file name; do
  # On main only, newest first. A pull request's run is that branch's business.
  runs=$(gh api "repos/$R/actions/workflows/$file/runs?branch=main&per_page=20" \
    -q '.workflow_runs[] | select(.event != "pull_request" and .status == "completed" and .conclusion != "skipped" and .conclusion != "neutral") | [.id, .conclusion, .run_attempt] | @tsv')
  [ -n "$runs" ] || continue
  red=$(awk -F'\t' '$2 == "success" { exit } { n++ } END { print n + 0 }' <<< "$runs")
  [ "$red" -gt 0 ] || continue
  IFS=$'\t' read -r id _ attempt <<< "$(head -1 <<< "$runs")"
  jobs=$(gh api "repos/$R/actions/runs/$id/jobs?per_page=100" \
    -q '.jobs[] | select(.conclusion != "success" and .conclusion != "skipped") | [(.runner_id // 0), .name] | @tsv')
  # runner_id 0: the job never got a machine, so nothing was tested.
  if [ -n "$jobs" ] && ! grep -qv $'^0\t' <<< "$jobs"; then
    if [ "$attempt" -lt "$MAX_ATTEMPTS" ]; then
      [ "${RETRY:-1}" = 0 ] || gh run rerun "$id" -R "$R" --failed >/dev/null
      echo "$name: no machine from GitHub, started again (attempt $attempt of $MAX_ATTEMPTS)" >&2
      continue
    fi
    why="GitHub gave no machine $attempt times, so nothing was tested"
  else
    why="failed: $(cut -f2 <<< "$jobs" | tr '|' '/' | paste -sd',' - | sed 's/,/, /g')"
  fi
  echo "$file|main is red: $name|$red run(s) in a row on main did not pass. Newest $why. https://github.com/$R/actions/runs/$id"
done <<< "$files"
