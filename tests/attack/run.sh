#!/bin/bash
# Try to break it: random hostile use of a throwaway copy of the local database.
#
#   supabase db reset && bash tests/attack/run.sh        # about two minutes
#   bash tests/attack/run.sh 200 1000                    # 200 runs, seeds from 1000
#
# Run by hand before a big merge or a release, not in CI (it is random, and a
# red run needs a person). Needs python3 and the local stack. Two attacks:
#   * sim.py: adults, parents, Tara, a pro and Stripe do about 50 real actions
#     in random order while weeks pass. After every one, 17 rules must hold:
#     nobody charged twice, nothing refunded past what was paid, nobody
#     charged for someone else, no double spot, nobody becomes admin.
#   * fuzz.py: every function a signed-in person may call, with blank, huge,
#     negative, year 1000 and script-shaped values. A caller who changes a row
#     that is not theirs fails the run; raw database errors are listed.
# Then it plants two bugs and must catch both: an attack that cannot see a
# known bug proves nothing. A failing seed repeats exactly: run it again.
#
# Fixtures: none in your database. Everything happens in copies named
# attack_*, dropped at the end.
set -uo pipefail
cd "$(dirname "$0")"
SEEDS=${1:-60}; FROM=${2:-1}; STEPS=300; DB=${DB:-supabase_db_FXE-Tennis}
[ -e /tmp/fxe-ui-tests.lock ] && { echo "A UI test run holds the local database. Wait for it to finish."; exit 1; }
T=$(mktemp -d); export ATTACK_IDS="$T/ids.json" PYTHONDONTWRITEBYTECODE=1
pg() { docker exec "$DB" "$@"; }
sql() { pg psql -qU supabase_admin -d postgres -v ON_ERROR_STOP=1 "$@"; }
drop() { for d in attack attack_1 attack_2 attack_3 attack_4 attack_p1 attack_p2; do sql -c "set client_min_messages=error" -c "drop database if exists $d with (force)"; done; }
trap 'drop; rm -rf "$T"' EXIT
python3 -m venv "$T/v" && "$T/v/bin/pip" -q install 'psycopg[binary]==3.2.*' 2>/dev/null || { echo "Couldn't install psycopg."; exit 1; }
PY="$T/v/bin/python"
drop; sql -c "create database attack owner postgres" || exit 1
pg sh -c "pg_dump -U supabase_admin -Fc postgres > /tmp/attack.dump; pg_restore -U supabase_admin -d attack /tmp/attack.dump 2>/tmp/attack.err; rm -f /tmp/attack.dump"
"$PY" seed.py || { echo "FAIL: the copy could not be set up"; exit 1; }
for d in 1 2 3 4 p1 p2; do sql -c "create database attack_$d template attack owner postgres" || exit 1; done
bad=0
# Many short runs, not a few long ones: once enough weeks have passed every
# session is over and little is left to break. Four copies, side by side.
lane() { local i=$1 k s; for ((k = 0; k < SEEDS; k += 4)); do s=$((FROM + k + i - 1)); [ "$s" -lt $((FROM + SEEDS)) ] || break
  ATTACK_DB=attack_$i "$PY" sim.py "$s" "$STEPS" > "$T/sim.$s" 2>&1 || echo "$s" >> "$T/red"; done; }
for i in 1 2 3 4; do lane $i & done; wait
if [ -e "$T/red" ]; then bad=1; for s in $(sort -n "$T/red"); do echo "FAIL seed $s"; tail -1 "$T/sim.$s"; done
else echo "ok   $("$PY" -c "import json,glob
r=[json.loads(open(f).read().splitlines()[-1]) for f in glob.glob('$T/sim.*')]
never=set.intersection(*[set(x['never']) for x in r])
print(len(r),'runs,',sum(x['ok'] for x in r),'actions, no rule broken. Never got through:',', '.join(sorted(never)) or 'none')")"; fi
# Planted bugs: each must be caught within 60 seeds.
n=0; for f in planted/*.sql; do n=$((n + 1)); caught=
  for ((s = 1; s <= 60; s++)); do ATTACK_DB=attack_p$n "$PY" sim.py $s "$STEPS" "$f" > "$T/plant" 2>&1; r=$?
    [ $r = 1 ] && grep -q '"broke": {"' "$T/plant" && { caught=$s; break; }; done
  if [ -n "$caught" ]; then echo "ok   planted $(basename "$f" .sql): caught (seed $caught)"; else bad=1; echo "FAIL planted $(basename "$f" .sql): not caught"; tail -2 "$T/plant"; fi
done
if ATTACK_DB=attack_1 "$PY" fuzz.py "$FROM" 15 > "$T/fuzz" 2>&1; then echo "ok   $(grep ' calls ' "$T/fuzz"), nobody else's rows touched"; else bad=1; echo "FAIL fuzz"; grep -E 'TOUCHED|Error' "$T/fuzz"; fi
grep SLOW "$T/fuzz"; echo "raw database errors a person could be shown (not a failure): $(grep -c "^('" "$T/fuzz")"
exit $bad
