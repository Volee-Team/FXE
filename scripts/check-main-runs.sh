#!/bin/bash
# check-main-runs.sh: which of our workflows are red on main right now?
# One line each, key|title|detail, read by production-issues.sh.
#
# 2026-12-27: the tests on main were red after four merges in a row. GitHub had
# said so each time, in a list that also holds every branch's failures, and
# nobody read it. An alert has to be rare to be read, so this says only what is
# red on main and stays red:
#   - the newest FINISHED run counts, so a red followed by a green says nothing;
#   - a run cancelled before any job began (a newer one took its place) says
#     nothing either way, so the run before it counts;
#   - a run that only lacked a Mac is started again (three times at most) and
#     is not reported until those are used up. A job that failed only after the
#     Mac was given up on (a "did the tests pass" job) is part of that; one that
#     failed by itself is told at once.
# Main watch itself is left out: its own runs cancel each other, and an issue
# about them would refuse every merge until the next one ran.
# doc-dates.yml too: it is red by design once a date has passed and keeps an
# issue of its own. Here it would refuse every merge over a date, the freeze
# the push gate was freed from (independent review, 2026-12-28).
# RETRY=0 only looks. Needs gh, with actions:write to start a run again.
set -euo pipefail
R=${GH_REPO:-Volee-Team/FXE}
MAX_ATTEMPTS=4
files=$(gh api "repos/$R/actions/workflows?per_page=100" \
  -q '.workflows[] | select(.state == "active" and (.path | startswith(".github/workflows/"))) | [(.path | split("/") | last), .name] | @tsv')
[ -n "$files" ] || { echo "check-main-runs: GitHub listed no workflows" >&2; exit 1; }
while IFS=$'\t' read -r file name; do
  case "$file" in main-watch.yml|doc-dates.yml) continue ;; esac
  # On main only, newest first. A pull request's run is that branch's business.
  runs=$(gh api "repos/$R/actions/workflows/$file/runs?branch=main&per_page=20" \
    -q '.workflow_runs[] | select(.event != "pull_request" and .status == "completed" and .conclusion != "skipped" and .conclusion != "neutral") | [.id, .conclusion, .run_attempt] | @tsv')
  while [ -n "$runs" ]; do
    IFS=$'\t' read -r id verdict attempt <<< "$(head -1 <<< "$runs")"
    [ "$verdict" != success ] || break
    # runner_id 0: the job never got a machine, so nothing was tested. A job
    # that began after that one was given up on is written as 0 too.
    jobs=$(gh api "repos/$R/actions/runs/$id/jobs?per_page=100" \
      -q '[.jobs[] | select(.conclusion != "success" and .conclusion != "skipped")] as $bad
        | ([$bad[] | select((.runner_id // 0) == 0) | .completed_at] | min) as $gone
        | $bad[] | [(if $gone != null and .started_at >= $gone then 0 else (.runner_id // 0) end), .name] | @tsv')
    [ "$verdict" = cancelled ] && [ -z "$jobs" ] || break
    runs=$(tail -n +2 <<< "$runs")
  done
  [ -n "$runs" ] && [ "$verdict" != success ] || continue
  red=$(awk -F'\t' '$2 == "success" { exit } { n++ } END { print n + 0 }' <<< "$runs")
  if [ -n "$jobs" ] && ! grep -qv $'^0\t' <<< "$jobs"; then
    why="GitHub gave no machine $attempt time(s), so nothing was tested"
    if [ "$attempt" -lt "$MAX_ATTEMPTS" ]; then
      # A refusal (the run is too old, gh is unwell) is told, and the other
      # workflows are still read.
      if [ "${RETRY:-1}" = 0 ] || gh run rerun "$id" -R "$R" --failed >/dev/null; then
        echo "$name: no machine from GitHub, started again (attempt $attempt of $MAX_ATTEMPTS)" >&2
        continue
      fi
      why="$why, and it could not be started again"
    fi
  else
    why="failed: $(cut -f2 <<< "$jobs" | tr '|' '/' | paste -sd',' - | sed 's/,/, /g')"
  fi
  echo "$file|main is red: $name|$red run(s) in a row on main did not pass. Newest $why. https://github.com/$R/actions/runs/$id"
done <<< "$files"
