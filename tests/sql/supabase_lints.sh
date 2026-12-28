#!/bin/bash
# Supabase's own database linter (splinter) as a second opinion on ours.
#
#   bash tests/sql/supabase_lints.sh            # the local database
#   bash tests/sql/supabase_lints.sh --hosted   # production, read-only
#
# Our probes were written by the people who wrote the schema, so they share its
# blind spots. These rules were written by someone else: a function a
# signed-out visitor can run, one that executes SQL text handed to it, a table
# with row security off, a view that reads as its owner.
#
# A finding passes only when its key is in tests/supabase-lints-accepted.txt.
# Left out on purpose:
#   * the speed and upkeep rules (an unused index is not a leak)
#   * rls_enabled_no_policy: locked shut is how we want those tables
#   * authenticated_security_definer_function_executable: every RPC the app
#     calls is one (CLAUDE.md, hard rule 11). Who may call which is asserted by
#     tests/sql/grants_are_explicit.sql and scripts/hosted-smoke-functions.txt.
#
# First it plants a function a signed-out visitor could run, inside a
# transaction that is rolled back, and has to find it. A linter that finds
# nothing because it broke would otherwise look like a clean one.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
T=$(mktemp -d); trap 'rm -r "$T"' EXIT

judge() { python3 tests/supabase_lints.py "$@"; }

if [ "${1:-}" = "--hosted" ]; then
  # hosted-read.sh takes one statement. The preamble only looks up the public
  # storage buckets for one rule, so that rule is asked here instead.
  sed '1,/^end \$\$;/d' tests/vendor/splinter.sql > "$T/select.sql"
  bash scripts/hosted-read.sh "$(cat "$T/select.sql")" > "$T/hosted.jsonl" || { echo "FAIL could not read hosted"; exit 1; }
  open=$(bash scripts/hosted-read.sh "select count(*) n from storage.buckets where public") || { echo "FAIL could not read hosted's buckets"; exit 1; }
  [ "$open" = '{"n": 0}' ] || { echo "FAIL public storage buckets: $open"; exit 1; }
  judge "$T/hosted.jsonl"; exit $?
fi

lint() {  # $1 = SQL to run first, in the same rolled-back transaction
  { echo "begin;"; echo "$1"; cat tests/vendor/splinter.sql; echo ";"; echo "rollback;"; } |
    docker exec -i "$DB" psql -U postgres -d postgres -q --csv -v ON_ERROR_STOP=1 -f - 2>"$T/err"
}

lint "create function public.planted_for_the_linter() returns int language sql security definer set search_path = '' as 'select 1';
      grant execute on function public.planted_for_the_linter() to anon;" > "$T/planted.csv" \
  || { echo "FAIL the linter did not run:"; head -3 "$T/err"; exit 1; }
grep -q '^anon_security_definer_function_executable,.*planted_for_the_linter' "$T/planted.csv" \
  || { echo "FAIL the linter missed the planted function, so its silence proves nothing"; exit 1; }

lint "" > "$T/real.csv" || { echo "FAIL the linter did not run:"; head -3 "$T/err"; exit 1; }
judge "$T/real.csv"
