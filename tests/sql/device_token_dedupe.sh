#!/bin/bash
# device_token_dedupe.sh
#
# 20261221000001 cuts every token stored on more than one account down to
# one row before it adds the unique constraint on devices.apns_token, and
# that cleanup is the part hosted depends on (hosted may hold duplicates:
# that was the bug). A .sql probe cannot test it: the seed has no devices
# and the constraint makes a duplicate impossible to plant. This drops the
# constraint inside one transaction, plants rows, runs the REAL migration
# file over them, reads them back, and rolls everything back.
#
# Expected, worked by hand from the rule (the newest updated_at wins, a tie
# goes to the higher account id):
#   dedupe-newest  Maria 2099-01-01, Ken 2099-01-02  -> Ken's only
#   dedupe-tie     Ken t, Rob the same t             -> Rob's only (4444... > 3333...)
#   dedupe-solo    Maria 2000-01-01                  -> survives
#   exactly 3 rows match 'dedupe-%' afterwards.
#
# MIGRATION=<path> runs another copy of the file. To see it red, run a copy
# with the cleanup's `>` flipped to `<`: the oldest row survives, so
# dedupe-newest keeps Maria's and dedupe-tie keeps Ken's.
#
# Usage: bash tests/sql/device_token_dedupe.sh
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
MIGRATION=${MIGRATION:-supabase/migrations/20261221000001_device_token_one_account.sql}
PSQL=${FXE_PSQL:-docker exec -i $DB psql -U postgres -d postgres}

MARIA=22222222-2222-2222-2222-222222222222
KEN=33333333-3333-3333-3333-333333333333
ROB=44444444-4444-4444-4444-444444444444

out=$({
  echo "begin;"
  cat <<SQL
alter table public.devices drop constraint devices_apns_token_key;
insert into public.devices (account_id, apns_token, platform, updated_at) values
  ('$MARIA', 'dedupe-newest', 'ios', timestamptz '2099-01-01 00:00+00'),
  ('$KEN',   'dedupe-newest', 'ios', timestamptz '2099-01-02 00:00+00'),
  ('$KEN',   'dedupe-tie',    'ios', timestamptz '2099-02-01 00:00+00'),
  ('$ROB',   'dedupe-tie',    'ios', timestamptz '2099-02-01 00:00+00'),
  ('$MARIA', 'dedupe-solo',   'ios', timestamptz '2000-01-01 00:00+00');
\pset format unaligned
\pset tuples_only on
select 'before|' || count(*) from public.devices where apns_token like 'dedupe-%';
\pset tuples_only off
SQL
  cat "$MIGRATION"
  cat <<'SQL'
\pset tuples_only on
select 'after|' || apns_token || '|' || account_id
  from public.devices where apns_token like 'dedupe-%' order by apns_token;
select 'count|' || count(*) from public.devices where apns_token like 'dedupe-%';
rollback;
SQL
} | $PSQL -q -v ON_ERROR_STOP=1 -f - 2>&1)

expect() {
  if echo "$out" | grep -qxF "$1"; then echo "  ok    $1"; else echo "  MISS  $1"; bad=1; fi
}
bad=0
# Before the migration: the duplicates really were planted.
expect 'before|5'
expect "after|dedupe-newest|$KEN"
expect "after|dedupe-solo|$MARIA"
expect "after|dedupe-tie|$ROB"
expect 'count|3'

if [ "$bad" -eq 0 ]; then
  echo "PASS device_token_dedupe: one row per token, the newest kept, a tie to the higher account id"
else
  echo "FAIL device_token_dedupe"
  echo "$out" | sed 's/^/    /'
  exit 1
fi
