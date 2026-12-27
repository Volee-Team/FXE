#!/usr/bin/env bash
# app-changed.sh WORKFLOW_FILE (CI): prints "true" when this run must build or
# walk the app on a Mac, "false" when nothing it covers changed.
#
# A pull request is the only run that may answer "false", and GitHub counts
# the jobs it skips as passed, so every doubt is a "true" or a failure:
#   - any other event (a merge to main, a run by hand) is always "true";
#   - the comparison is with main, not the PR's own base: a PR opened on top
#     of another branch and then pointed at main gets no new run;
#   - a file moved out of FXETennis/ counts (--no-renames lists both paths);
#   - a comparison that cannot be made exits 1, which fails the required
#     "Did Swift change?" job instead of skipping the build.
#
# Self-test: tests/ci-gates-selftest.sh.
set -euo pipefail
workflow=${1:?usage: app-changed.sh WORKFLOW_FILE}
if [ "${GITHUB_EVENT_NAME:-}" != pull_request ]; then echo true; exit 0; fi
changed=$(git diff --no-renames --name-only "origin/main...HEAD")
if grep -qE '^(FXETennis|FXETennisTests|FXETennisUITests)/|^project\.yml$|^supabase/migrations/|^supabase/seed\.sql$|^scripts/(app-changed|ci-ui-tests|app-fingerprint|check-ui-test-record)\.sh$' <<< "$changed" \
   || grep -qxF ".github/workflows/$workflow" <<< "$changed"; then
  echo true
else
  echo false
fi
