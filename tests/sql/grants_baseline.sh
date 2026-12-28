#!/bin/bash
# Every privilege a client role holds, equal to the committed list.
#
#   bash tests/sql/grants_baseline.sh           # compare
#   bash tests/sql/grants_baseline.sh --write   # after a migration that means to
#                                               # change one, on a fresh db reset
#
# A new grant shows up in the pull request as a line in tests/grants-baseline.txt
# for a person to read. scripts/check-hosted-grants.sh compares production with
# the same file, so the file has to be what the migrations make: CI runs this on
# a database built from nothing.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
T=$(mktemp -d); trap 'rm -r "$T"' EXIT
docker exec -i "$DB" psql -U postgres -d postgres -Atq -v ON_ERROR_STOP=1 < scripts/grants-snapshot.sql > "$T/raw" \
  && [ -s "$T/raw" ] || { echo "FAIL could not read the grants"; exit 1; }
LC_ALL=C sort "$T/raw" > "$T/now"
if [ "${1:-}" = "--write" ]; then cp "$T/now" tests/grants-baseline.txt; echo "written: $(wc -l < "$T/now" | tr -d ' ') lines"; exit 0; fi
if diff tests/grants-baseline.txt "$T/now" > "$T/diff"; then
  echo "PASS $(wc -l < "$T/now" | tr -d ' ') grant lines, as committed"
else
  echo "FAIL client grants changed (< committed, > this database). Meant it? --write, and commit the file:"
  grep '^[<>]' "$T/diff"; exit 1
fi
