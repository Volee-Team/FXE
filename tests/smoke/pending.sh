#!/usr/bin/env bash
# tests/smoke/pending.sh: hosted-smoke.sh's PENDING rule (2026-12-10).
#
# A throwaway commit adds a migration creating public.zz_smoke_pending_probe,
# which is on no database. Against hosted, with a two-function list (the
# probe and accept_waiver, which is on hosted):
#   1. SMOKE_BASE_REF set to the commit before: the probe reads PENDING, the
#      run passes, and accept_waiver is still checked (closed).
#   2. The same base, plus a made-up function no added migration creates: it
#      reads MISSING and the run fails (PENDING is only the branch's own).
#   3. SMOKE_BASE_REF unset (main, hosted-watch): the probe reads MISSING and
#      the run fails, as before the rule.
# Read-only against hosted; the commit lives in a temporary worktree only,
# and the script under test is this checkout's, run inside that worktree.
set -u
cd "$(dirname "$0")/../.." || exit 2
root=$(pwd)
tmp=$(mktemp -d)
wt="$tmp/wt"
git worktree add -q --detach "$wt" HEAD || exit 2
cleanup() {
  git -C "$root" worktree remove --force "$wt" >/dev/null 2>&1
  rm -f "$tmp/functions.txt" "$tmp/outside.txt"; rmdir "$tmp" 2>/dev/null
}
trap cleanup EXIT
base=$(git -C "$wt" rev-parse HEAD)
printf 'create or replace function public.zz_smoke_pending_probe(p_x uuid) returns void language sql as $$ select $$;\n' \
  > "$wt/supabase/migrations/29991231000001_zz_smoke_pending_probe.sql"
git -C "$wt" add supabase/migrations/29991231000001_zz_smoke_pending_probe.sql
git -C "$wt" -c user.name=probe -c user.email=probe@localhost commit -q -m "probe" || exit 2
printf 'zz_smoke_pending_probe\t{"p_x":"00000000-0000-0000-0000-000000000000"}\n' > "$tmp/functions.txt"
grep -P '^accept_waiver\t' "$root/scripts/hosted-smoke-functions.txt" >> "$tmp/functions.txt" 2>/dev/null \
  || grep "^accept_waiver	" "$root/scripts/hosted-smoke-functions.txt" >> "$tmp/functions.txt"

fail=0
ok() { echo "  ok    $1"; }
no() { echo "  FAIL  $1"; fail=1; }

out=$(cd "$wt" && SMOKE_BASE_REF="$base" SMOKE_FUNCTIONS="$tmp/functions.txt" bash "$root/scripts/hosted-smoke.sh"); code=$?
echo "$out" | grep -q '^PENDING rpc *zz_smoke_pending_probe' && ok "a PR's new function reads PENDING" || no "a PR's new function reads PENDING"
echo "$out" | grep -q '^closed rpc *accept_waiver' && ok "an existing function is still checked" || no "an existing function is still checked"
[ "$code" = 0 ] && ok "the PR run passes" || no "the PR run passes (exit $code)"

cp "$tmp/functions.txt" "$tmp/outside.txt"
printf 'zz_smoke_not_in_this_pr\t{"p_x":"00000000-0000-0000-0000-000000000000"}\n' >> "$tmp/outside.txt"
out=$(cd "$wt" && SMOKE_BASE_REF="$base" SMOKE_FUNCTIONS="$tmp/outside.txt" bash "$root/scripts/hosted-smoke.sh"); code=$?
echo "$out" | grep -q '^MISSING rpc *zz_smoke_not_in_this_pr' && ok "a 404 the branch did not add still reads MISSING" || no "a 404 the branch did not add still reads MISSING"
[ "$code" != 0 ] && ok "and fails the run" || no "and fails the run"

out=$(cd "$wt" && env -u SMOKE_BASE_REF SMOKE_FUNCTIONS="$tmp/functions.txt" bash "$root/scripts/hosted-smoke.sh"); code=$?
echo "$out" | grep -q '^MISSING rpc *zz_smoke_pending_probe' && ok "without a base it reads MISSING" || no "without a base it reads MISSING"
[ "$code" != 0 ] && ok "without a base the run fails" || no "without a base the run fails"
exit $fail
