#!/bin/bash
# Every call the apps on people's phones make still works on this database: the
# function is there, takes the arguments they send, and has a default for the
# ones they leave out, and is the only one that fits; the columns they read or
# write are open to them.
#
#   bash tests/sql/released_app_calls.sh
#   bash tests/sql/released_app_calls.sh --write    # after a release: rewrite the
#                                                   # list from the tags in RELEASED
#
# A phone keeps its old app for weeks after an update. Nine times by 2026-12-27
# the server and the app were each right and did not fit each other, the worst on
# launch day (2026-11-06). Not covered: what an answer holds (a column gone from
# one that is read whole), calls made signed out, edge functions, refusal codes
# (scripts/check-refusal-codes.sh, which also says when the App Store has a
# version this list lacks).
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
LIST=tests/released-app-calls.txt; DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
RELEASED="v1.0.0 v1.0.2 v1.0.3-18 v1.0.4-19 v1.0.5-20 v1.0.6-21 v1.1.0-22 v1.1.1-24 v1.1.2-25 v1.1.4-27"
if [ "${1:-}" = --write ]; then
  # shellcheck disable=SC2086
  python3 scripts/app-calls.py $RELEASED > "$LIST.new" && mv "$LIST.new" "$LIST" && echo "written: $(wc -l < "$LIST" | tr -d ' ') calls"; exit
fi
have=$(docker exec -i "$DB" psql -U postgres -d "${FXE_DB_NAME:-postgres}" -Atq -v ON_ERROR_STOP=1 <<'SQL'
select 'rpc ' || proname || ' ' || pronargdefaults || ' ' || coalesce(array_to_string(proargnames[1:pronargs], ' '), '')
from pg_proc where pronamespace = 'public'::regnamespace and has_function_privilege('authenticated', oid, 'execute');
select k || ' ' || c.relname || ' 0 ' || string_agg(a.attname, ' ') filter (where ok)
       || case when k = 'read' and bool_and(ok) then ' *' else '' end
from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped,
     (values ('read', 'select'), ('write', 'update')) v(k, privilege),
     lateral (select has_column_privilege('authenticated', c.oid, a.attnum, privilege) as ok) p
where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v', 'm')
group by k, c.relname having bool_or(ok);
SQL
) && [ -n "$have" ] || { echo "FAIL could not read the database"; exit 1; }
HAVE="$have" python3 - "$LIST" <<'PY'
import collections, os, sys
have = collections.defaultdict(list)
for line in os.environ["HAVE"].splitlines():
    kind, name, defaults, *names = line.split()
    have[kind, name].append((int(defaults), names))
calls = [l.split(" | ") for l in open(sys.argv[1]).read().splitlines() if l]
if len(calls) < 50: sys.exit(f"FAIL only {len(calls)} calls in {sys.argv[1]}")
bad = 0
for call, where in calls:
    kind, name, *args = call.split()
    sent, maybe = {a for a in args if a[-1] != "?"}, {a[:-1] for a in args if a[-1] == "?"}
    def fits(given, defaults, names):
        needed = set(names[:len(names) - defaults]) if kind == "rpc" else set()
        return needed <= given <= set(names)
    # Two that fit is as bad as none: the server cannot tell which was meant.
    if all(sum(fits(x, *h) for h in have[kind, name]) == 1 for x in (sent, sent | maybe)): continue
    bad += 1
    now = " or ".join(f"({', '.join(n + ('?' if kind == 'rpc' and i >= len(names) - d else '') for i, n in enumerate(names))})" for d, names in have[kind, name]) or "gone, or closed to a signed-in person"
    print(f"FAIL {call}\n     sent by {where}\n     here: {now[:300]}")
if not bad: print(f"PASS {len(calls)} calls of the released apps fit this database")
sys.exit(bool(bad))
PY
