#!/bin/bash
# Tara's review page saves (review-submit), end to end against the local stack
# with the edge functions served:
#
#   supabase functions serve &
#   bash tests/review/run.sh
#
# She has no account on that page: the token in the link is the only
# credential, and verify_jwt is off. What it proves, from the function's
# stated contract:
#   * a token nobody minted, or one that was revoked, reads nothing and saves
#     nothing (404), and its answers stay as they were;
#   * what she saves is what she gets when she opens the page again, a second
#     save replaces the first, and another page version starts empty;
#   * more than 200 KB is refused and leaves the saved answers alone, just
#     under it is kept;
#   * a body that is not an object of answers is refused.
#
# Fixtures: two links made here through admin_create_review_link, deleted
# with their answers at the end.
set -uo pipefail
API=${FXE_API_URL:-http://127.0.0.1:54321}
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
FN="$API/functions/v1/review-submit"
TARA_ACC=11111111-1111-1111-1111-111111111111

FAILED=0
check() { if [ "$2" = "$3" ]; then echo "  PASS  $1"; else echo "  FAIL  $1 (expected '$2', got '${3:0:200}')"; FAILED=1; fi; }
sql() { docker exec "$DB" psql -U postgres -d postgres -Atqc "$1"; }
TMP=$(mktemp -d)
LIVE=""; GONE=""
cleanup() {
  sql "delete from public.review_responses where token in ('$LIVE', '$GONE')" >/dev/null
  sql "delete from public.review_links where token in ('$LIVE', '$GONE')" >/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT

mint() { # as Tara, through her own function -> the token
  docker exec -i "$DB" psql -U postgres -d postgres -Atq <<SQL | tail -1
begin;
select set_config('request.jwt.claims', '{"sub":"$TARA_ACC","role":"authenticated"}', true);
select public.admin_create_review_link('review harness');
commit;
SQL
}
save() { # token, version, answers JSON -> "<status> <error or saved>"
  local body="$TMP/body"
  printf '{"token":"%s","page_version":"%s","answers":%s}' "$1" "$2" "$3" > "$body"
  post "@$body"
}
post() { # curl --data-binary argument -> "<status> <error or saved>"
  curl -s -w ' %{http_code}' -X POST "$FN" -H "Content-Type: application/json" --data-binary "$1" | python3 -c "
import json, sys
body, code = sys.stdin.read().rsplit(' ', 1)
try: d = json.loads(body)
except Exception: d = {}
print(code, d.get('error') or ('saved' if d.get('saved_at') else 'no answer'))"
}
load() { # token, version -> "<status> <answers or error>"
  curl -s -w ' %{http_code}' "$FN?token=$1&page_version=$2" | python3 -c "
import json, sys
body, code = sys.stdin.read().rsplit(' ', 1)
try: d = json.loads(body)
except Exception: d = {}
print(code, d['error'] if 'error' in d else json.dumps(d.get('answers'), sort_keys=True))"
}
sized() { # bytes of answers JSON to build: {"note":"xxx..."}
  python3 -c "print('{\"note\":\"' + 'x' * ($1 - 11) + '\"}', end='')"
}

LIVE=$(mint); GONE=$(mint)
check "fixture: two links minted" "32 32" "${#LIVE} ${#GONE}"

echo "── a link nobody minted"
NOBODY=harness-token-that-was-never-minted
check "reads nothing" "404 unknown_link" "$(load "$NOBODY" v1)"
check "saves nothing" "404 unknown_link" "$(save "$NOBODY" v1 '{"q1":"x"}')"
check "and no row was written" "0" "$(sql "select count(*) from public.review_responses where token = '$NOBODY'")"

echo "── save, then open the page again"
check "nothing saved yet reads empty" "200 null" "$(load "$LIVE" v1)"
check "the first save" "200 saved" "$(save "$LIVE" v1 '{"q1":"yes","q2":"no"}')"
check "opening it again shows it" '200 {"q1": "yes", "q2": "no"}' "$(load "$LIVE" v1)"
check "a second save" "200 saved" "$(save "$LIVE" v1 '{"q1":"changed"}')"
check "replaces the first, whole" '200 {"q1": "changed"}' "$(load "$LIVE" v1)"
check "another version of the page starts empty" "200 null" "$(load "$LIVE" v2)"
check "another link does not see it" "200 null" "$(load "$GONE" v1)"

echo "── a revoked link"
check "it saved while it was live" "200 saved" "$(save "$GONE" v1 '{"q1":"before"}')"
sql "update public.review_links set revoked_at = now() where token = '$GONE'" >/dev/null
check "reads nothing" "404 unknown_link" "$(load "$GONE" v1)"
check "saves nothing" "404 unknown_link" "$(save "$GONE" v1 '{"q1":"after"}')"
check "what it had is untouched" '{"q1": "before"}' "$(sql "select answers from public.review_responses where token = '$GONE'")"

echo "── the 200 KB limit"
check "one byte over is refused" "400 too_large" "$(save "$LIVE" v1 "$(sized 204801)")"
check "and the saved answers are untouched" '200 {"q1": "changed"}' "$(load "$LIVE" v1)"
check "exactly 200 KB is kept" "200 saved" "$(save "$LIVE" v1 "$(sized 204800)")"

echo "── bodies that are not answers"
check "a list" "400 bad_request" "$(save "$LIVE" v1 '[1]')"
check "not JSON" "400 bad_request" "$(post 'nope')"
check "a token of the wrong shape" "400 bad_request" "$(save "short" v1 '{"q1":"x"}')"
check "DELETE" "405" "$(curl -s -o /dev/null -w '%{http_code}' -X DELETE "$FN")"

if [ $FAILED -eq 0 ]; then echo "Review page saves: all checks passed."; else echo "Review page saves: FAILURES above."; exit 1; fi
