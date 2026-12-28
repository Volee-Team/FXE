#!/usr/bin/env bash
# Every page of Tara's laptop and the members' site, with as many people,
# clinics and payments as the real club has, and a year more.
#
#   bash scripts/size-check.sh            fills the LOCAL database, walks, resets
#   FXE_SIZE_OUT=<folder> bash scripts/size-check.sh     also keeps a picture of each page
#
# The seed has six clinics, so a list cut at 12 looked complete (2026-12-26) and
# one request per child looked like one request (2026-12-28). Run it before a
# release and after a change to a list. It never touches hosted: the database is
# the container on this Mac. About two minutes.
set -euo pipefail
cd "$(dirname "$0")/.."
DB=supabase_db_FXE-Tennis
if [ -d /tmp/fxe-ui-tests.lock ] && kill -0 "$(cat /tmp/fxe-ui-tests.lock/pid 2>/dev/null)" 2>/dev/null; then
  echo "A UI test run holds the local database. Wait for it to finish." >&2; exit 2
fi
trap 'echo "Putting the local seed back..."; supabase db reset >/dev/null 2>&1 || echo "supabase db reset failed: run it by hand" >&2' EXIT
supabase db reset >/dev/null 2>&1
docker exec -i "$DB" psql -U supabase_admin -d postgres -At < tests/size/seed.sql | tail -1
[ -n "${FXE_SIZE_OUT:-}" ] && mkdir -p "$FXE_SIZE_OUT"
cd web && FXE_SIZE=1 npx playwright test size.spec.mjs
