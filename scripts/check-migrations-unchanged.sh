#!/usr/bin/env bash
# check-migrations-unchanged.sh: no migration that is on main was edited,
# renamed or deleted on this branch.
#
# Hosted knows an applied migration by its number, so a renamed file is a new
# migration to it: the next `supabase db push` runs the old SQL again on live
# data. --no-renames shows a rename as a delete plus an add.
#
# Self-test: tests/ci-gates-selftest.sh.
set -euo pipefail
BASE=${MIGRATION_BASE:-origin/main}
changed=$(git diff --no-renames --name-status --diff-filter=MDT "$BASE...HEAD" -- supabase/migrations/)
if [ -n "$changed" ]; then
  echo "::error::These migrations are on main and were edited (M), or renamed or deleted (D):"
  echo "$changed"
  echo ""
  echo "A migration that may already be applied to the hosted database must stay"
  echo "as it is. Add a new migration that changes what you need instead."
  exit 1
fi
echo "No migration on main was edited, renamed or deleted."
