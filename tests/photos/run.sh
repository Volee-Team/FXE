#!/bin/bash
# Clinic photos end to end (20261202000001) against the local stack with the
# Storage API running and the edge functions served:
#
#   bash tests/photos/make-env.sh > /tmp/photos.env
#   supabase functions serve --env-file /tmp/photos.env &
#   bash tests/photos/run.sh /tmp/photos.env
#
# What it proves, each check written from the rule, not the code:
#   (a) only Tara uploads: signed out 401, a player 403, a pro 403; a bad or
#       unknown clinic is refused; and nobody, Tara included, writes into the
#       bucket through the Storage API directly (there is no insert policy);
#   (b) a phone JPEG's place is removed on the server: a file carrying an
#       Exif GPS block, XMP naming a place, an ICC block, a comment, a
#       Photoshop block and a second image after the end is stored as the
#       bare image, byte for byte, under <clinic id in lower case>/<uuid>.jpg;
#   (c) not a JPEG (a PNG, junk, a file cut short) is refused with nothing
#       written; over 1 MB after stripping is refused; a file of mostly
#       metadata (comments, or APP0s that are not the plain JFIF header)
#       that strips under 1 MB is stored; over 2 MB is refused, with a
#       Content-Length and sent chunked (the local gateway forwards a
#       chunked body with a Content-Length, so the function's own byte count
#       is pinned by tests/photos/body.test.ts instead);
#   (d) through the Storage API, a player on the message's audience
#       downloads the photo, and cannot upsert over it, rewrite it, move it,
#       copy it, sign a URL for it (one or several), list its folder or delete
#       it; someone not on the clinic cannot download it; Tara, with the
#       same requests, signs one and several and lists the folder;
#   (e) a pro downloads a photo on the pros' board and cannot sign one;
#   (f) the nightly purge refuses anyone without PHOTO_PURGE_TOKEN (the
#       service role key included), removes a photo whose clinic ended 90
#       days and a minute ago through the Storage API, keeps one that ended
#       a minute short of 90 days, and leaves the message and its
#       photo_paths as they were.
#
# Fixtures: Maria is put on FAR (You're In!); two seed clinics are moved into
# the past for (f) and put back; every message, registration and object made
# here is removed at the end (the DIRTY DATABASE rule in tests/run-probes.sh).

set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1

ENVFILE=${1:-${PHOTOS_ENV_FILE:-/tmp/photos.env}}
PURGE_TOKEN=${PHOTO_PURGE_TOKEN:-$(grep '^PHOTO_PURGE_TOKEN=' "$ENVFILE" 2>/dev/null | cut -d= -f2)}
ENV=$(supabase status -o env 2>/dev/null)
val() { echo "$ENV" | sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p"; }
API=${FXE_API_URL:-$(val API_URL)}
ANON=$(val ANON_KEY)
SERVICE=$(val SERVICE_ROLE_KEY)
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
FN="$API/functions/v1/clinic-photo-upload"
PURGE="$API/functions/v1/clinic-photo-purge"
S="$API/storage/v1"

FAR=d0000000-0000-0000-0000-000000000002
FAR_UP=D0000000-0000-0000-0000-000000000002
OLD=d0000000-0000-0000-0000-000000000003
RECENT=d0000000-0000-0000-0000-000000000004
MARIA_P=a0000000-0000-0000-0000-000000000001
STAMP="photo harness $(date +%s)"

FAILED=0
check() { if [ "$2" = "$3" ]; then echo "  PASS  $1"; else echo "  FAIL  $1 (expected '$2', got '$3')"; FAILED=1; fi; }
sql() { docker exec -i "$DB" psql -U postgres -d postgres -Atq -c "$1"; }
field() { python3 -c "
import sys,json
try: d=json.load(sys.stdin); print(d$1 if d is not None else '')
except Exception: print('')"; }
token_for() { curl -s -X POST "$API/auth/v1/token?grant_type=password" -H "apikey: $ANON" -H "Content-Type: application/json" \
  -d "{\"email\":\"$1\",\"password\":\"password\"}" | field "['access_token']"; }
upload() { # jwt-or-empty clinic file -> "<status> <json>"
  local auth=(); [ -n "$1" ] && auth=(-H "Authorization: Bearer $1")
  curl -s -w ' %{http_code}' -X POST "$FN?clinic_id=$2" -H "apikey: $ANON" ${auth[@]+"${auth[@]}"} \
       -H "Content-Type: image/jpeg" --data-binary "@$3" | awk '{code=$NF; $NF=""; sub(/ $/, ""); print code " " $0}'; }
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
objects() { sql "select count(*) from storage.objects where bucket_id = 'clinic-photos'"; }
send() { # body clinic audience path -> message id
  sql "select set_config('request.jwt.claims', '{\"sub\":\"11111111-1111-1111-1111-111111111111\"}', true);
       set local role authenticated;
       select id from public.send_clinic_message('$2', '$3', '$STAMP $1', array['$4']);" | tail -1; }

[ -n "$API" ] && [ -n "$ANON" ] && [ -n "$SERVICE" ] || { echo "No local API settings from supabase status"; exit 2; }
[ -n "$PURGE_TOKEN" ] || { echo "No PHOTO_PURGE_TOKEN in $ENVFILE. Run: bash tests/photos/make-env.sh > $ENVFILE, and serve with it"; exit 2; }
if [ "$(code -X POST "$FN")" = "404" ]; then echo "clinic-photo-upload is not being served. Run: supabase functions serve"; exit 1; fi

TMP=$(mktemp -d)
python3 tests/photos/make_jpegs.py "$TMP"
TARA=$(token_for tara@fxe.test); MARIA=$(token_for maria@fxe.test); ROB=$(token_for rob@fxe.test); PRO=$(token_for pro@fxe.test)
[ -n "$TARA" ] && [ -n "$MARIA" ] && [ -n "$ROB" ] && [ -n "$PRO" ] || { echo "Could not sign in the seed accounts"; exit 2; }
CLINIC_DATES=$(sql "select string_agg(id || '=' || starts_at || '=' || ends_at, ',') from public.clinics where id in ('$OLD', '$RECENT')")
sql "insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes)
     values ('$FAR', '$MARIA_P', 'in', 'self', 1800, true, 60) on conflict do nothing" >/dev/null
MADE_REG=$(sql "select id from public.registrations where clinic_id = '$FAR' and player_id = '$MARIA_P' and status = 'in'")

echo "════ Clinic photos (upload, strip, Storage API, purge) ════"

# ---- (a) who uploads
N0=$(objects)
check "signed out -> 401" "401" "$(upload "" "$FAR" "$TMP/base.jpg" | cut -d' ' -f1)"
out=$(upload "$MARIA" "$FAR" "$TMP/base.jpg")
check "a player -> 403 not_authorized" "403 not_authorized" "${out%% *} $(echo "${out#* }" | field "['error']")"
check "a pro -> 403" "403" "$(upload "$PRO" "$FAR" "$TMP/base.jpg" | cut -d' ' -f1)"
check "a malformed clinic id -> 400" "400" "$(upload "$TARA" "not-a-clinic" "$TMP/base.jpg" | cut -d' ' -f1)"
check "an unknown clinic -> 404" "404" "$(upload "$TARA" "00000000-0000-0000-0000-00000000dead" "$TMP/base.jpg" | cut -d' ' -f1)"
code -X POST "$S/object/clinic-photos/$FAR/direct-tara.jpg" -H "apikey: $ANON" -H "Authorization: Bearer $TARA" -H "Content-Type: image/jpeg" --data-binary "@$TMP/base.jpg" >/dev/null
code -X POST "$S/object/clinic-photos/$FAR/direct-maria.jpg" -H "apikey: $ANON" -H "Authorization: Bearer $MARIA" -H "Content-Type: image/jpeg" --data-binary "@$TMP/base.jpg" >/dev/null
code -X POST "$S/object/clinic-photos/$FAR/direct-anon.jpg" -H "apikey: $ANON" -H "Content-Type: image/jpeg" --data-binary "@$TMP/base.jpg" >/dev/null
check "nothing written by the refusals or a direct Storage API upload (Tara, a player, anon)" "$N0" "$(objects)"

# ---- (b) the place is removed
out=$(upload "$TARA" "$FAR_UP" "$TMP/gps.jpg")
check "Tara uploads a GPS-tagged JPEG -> 200" "200" "${out%% *}"
P=$(echo "${out#* }" | field "['path']")
check "path is <clinic id in lower case>/<uuid>.jpg" "yes" \
  "$(echo "$P" | grep -qE "^$FAR/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$" && echo yes || echo "no: $P")"
curl -s -o "$TMP/stored.jpg" "$S/object/authenticated/clinic-photos/$P" -H "apikey: $ANON" -H "Authorization: Bearer $TARA"
check "stored bytes are the bare image, byte for byte" "same" "$(cmp -s "$TMP/stored.jpg" "$TMP/base.jpg" && echo same || echo "differ ($(wc -c < "$TMP/stored.jpg") bytes)")"
check "no APP1 marker in the stored bytes" "0" "$(python3 -c "import sys;print(open(sys.argv[1],'rb').read().count(b'\xff\xe1'))" "$TMP/stored.jpg")"
check "no Exif, XMP, GPS or place text in the stored bytes" "0" \
  "$(python3 -c "import sys;b=open(sys.argv[1],'rb').read();print(sum(b.count(x) for x in [b'Exif',b'xmpmeta',b'GPS',b'Charlotte',b'FXE',b'ICC_PROFILE',b'Photoshop']))" "$TMP/stored.jpg")"
check "the GPS latitude's bytes are gone" "0" "$(python3 -c "import sys;print(open(sys.argv[1],'rb').read().count(open(sys.argv[2],'rb').read()))" "$TMP/stored.jpg" "$TMP/lat.bin")"
check "APP0 (JFIF) is kept" "1" "$(python3 -c "import sys;print(open(sys.argv[1],'rb').read()[2:11].count(b'\xff\xe0\x00\x10JFIF'))" "$TMP/stored.jpg")"
check "stored as image/jpeg" "image/jpeg" "$(sql "select metadata->>'mimetype' from storage.objects where bucket_id = 'clinic-photos' and name = '$P'")"

# ---- (c) what is refused
N1=$(objects)
out=$(upload "$TARA" "$FAR" "$TMP/png.png"); check "a PNG -> 415 not_jpeg" "415 not_jpeg" "${out%% *} $(echo "${out#* }" | field "['error']")"
check "junk -> 415" "415" "$(upload "$TARA" "$FAR" "$TMP/garbage.bin" | cut -d' ' -f1)"
check "a JPEG cut short -> 415" "415" "$(upload "$TARA" "$FAR" "$TMP/truncated.jpg" | cut -d' ' -f1)"
out=$(upload "$TARA" "$FAR" "$TMP/bigscan.jpg"); check "over 1 MB after stripping -> 413 too_large" "413 too_large" "${out%% *} $(echo "${out#* }" | field "['error']")"
check "over 2 MB -> 413" "413" "$(upload "$TARA" "$FAR" "$TMP/huge.jpg" | cut -d' ' -f1)"
check "over 2 MB sent chunked, with no Content-Length -> 413" "413" \
  "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$FN?clinic_id=$FAR" -H "apikey: $ANON" -H "Authorization: Bearer $TARA" \
       -H "Content-Type: image/jpeg" -H "Transfer-Encoding: chunked" --data-binary "@$TMP/huge.jpg")"
check "nothing written by the refusals" "$N1" "$(objects)"
out=$(upload "$TARA" "$FAR" "$TMP/commeta.jpg")
check "1.5 MB of mostly metadata strips under 1 MB and is stored" "200" "${out%% *}"
P_META=$(echo "${out#* }" | field "['path']")
check "  ... as the bare image" "$(wc -c < "$TMP/base.jpg" | tr -d ' ')" "$(sql "select (metadata->>'size') from storage.objects where bucket_id = 'clinic-photos' and name = '$P_META'")"
out=$(upload "$TARA" "$FAR" "$TMP/app0big.jpg")
check "1.1 MB of APP0s that are not plain JFIF is stored" "200" "${out%% *}"
P_APP0=$(echo "${out#* }" | field "['path']")
check "  ... as the bare image" "$(wc -c < "$TMP/base.jpg" | tr -d ' ')" "$(sql "select (metadata->>'size') from storage.objects where bucket_id = 'clinic-photos' and name = '$P_APP0'")"

# ---- (d) the Storage API as a player
MSG=$(send "everyone photo" "$FAR" "everyone" "$P")
check "Tara sends it to everyone on FAR" "yes" "$([ -n "$MSG" ] && echo yes || echo no)"
curl -s -o "$TMP/maria.jpg" -w '' "$S/object/authenticated/clinic-photos/$P" -H "apikey: $ANON" -H "Authorization: Bearer $MARIA"
check "Maria (You're In!) downloads it" "same" "$(cmp -s "$TMP/maria.jpg" "$TMP/base.jpg" && echo same || echo differ)"
check "Maria downloads it by the plain object route too" "200" "$(code "$S/object/clinic-photos/$P" -H "apikey: $ANON" -H "Authorization: Bearer $MARIA")"
check "Rob (not on FAR) cannot download it" "400" "$(code "$S/object/authenticated/clinic-photos/$P" -H "apikey: $ANON" -H "Authorization: Bearer $ROB")"
check "signed out cannot download it" "400" "$(code "$S/object/authenticated/clinic-photos/$P" -H "apikey: $ANON")"
M=(-H "apikey: $ANON" -H "Authorization: Bearer $MARIA")
out=$(curl -s -X POST "$S/object/sign/clinic-photos/$P" "${M[@]}" -H "Content-Type: application/json" -d '{"expiresIn":60}')
check "Maria cannot sign a URL" "" "$(echo "$out" | field "['signedURL']")"
out=$(curl -s -X POST "$S/object/sign/clinic-photos" "${M[@]}" -H "Content-Type: application/json" -d "{\"expiresIn\":60,\"paths\":[\"$P\"]}")
check "Maria cannot sign several" "" "$(echo "$out" | python3 -c "
import sys,json
try: d=json.load(sys.stdin); print(''.join((x.get('signedURL') or '') for x in d) if isinstance(d,list) else '')
except Exception: print('')")"
out=$(curl -s -X POST "$S/object/list/clinic-photos" "${M[@]}" -H "Content-Type: application/json" -d "{\"prefix\":\"$FAR\"}")
check "Maria lists nothing in the clinic's folder" "0" "$(echo "$out" | python3 -c "
import sys,json
try: d=json.load(sys.stdin); print(len(d) if isinstance(d,list) else 0)
except Exception: print(0)")"
code -X POST "$S/object/clinic-photos/$P" "${M[@]}" -H "x-upsert: true" -H "Content-Type: image/jpeg" --data-binary "@$TMP/commeta.jpg" >/dev/null
code -X PUT "$S/object/clinic-photos/$P" "${M[@]}" -H "Content-Type: image/jpeg" --data-binary "@$TMP/commeta.jpg" >/dev/null
curl -s -o "$TMP/after.jpg" "$S/object/authenticated/clinic-photos/$P" -H "apikey: $ANON" -H "Authorization: Bearer $TARA"
check "Maria's upsert and PUT over it change nothing" "same" "$(cmp -s "$TMP/after.jpg" "$TMP/base.jpg" && echo same || echo differ)"
code -X POST "$S/object/move" "${M[@]}" -H "Content-Type: application/json" -d "{\"bucketId\":\"clinic-photos\",\"sourceKey\":\"$P\",\"destinationKey\":\"$FAR/moved.jpg\"}" >/dev/null
code -X POST "$S/object/copy" "${M[@]}" -H "Content-Type: application/json" -d "{\"bucketId\":\"clinic-photos\",\"sourceKey\":\"$P\",\"destinationKey\":\"$FAR/copied.jpg\"}" >/dev/null
code -X DELETE "$S/object/clinic-photos" "${M[@]}" -H "Content-Type: application/json" -d "{\"prefixes\":[\"$P\"]}" >/dev/null
code -X DELETE "$S/object/clinic-photos/$P" "${M[@]}" >/dev/null
check "Maria's move, copy and deletes change nothing" "$P|" \
  "$(sql "select string_agg(name, ',' order by name) from storage.objects where bucket_id = 'clinic-photos' and name in ('$P', '$FAR/moved.jpg', '$FAR/copied.jpg')")|$(sql "select string_agg(name, ',') from storage.objects where bucket_id = 'clinic-photos' and name in ('$FAR/moved.jpg', '$FAR/copied.jpg')")"
out=$(curl -s -X POST "$S/object/sign/clinic-photos/$P" -H "apikey: $ANON" -H "Authorization: Bearer $TARA" -H "Content-Type: application/json" -d '{"expiresIn":60}')
URL=$(echo "$out" | field "['signedURL']")
check "Tara can sign a URL" "yes" "$([ -n "$URL" ] && echo yes || echo no)"
check "  ... and it serves the photo" "200" "$(code "$S$URL")"
T=(-H "apikey: $ANON" -H "Authorization: Bearer $TARA")
out=$(curl -s -X POST "$S/object/sign/clinic-photos" "${T[@]}" -H "Content-Type: application/json" -d "{\"expiresIn\":60,\"paths\":[\"$P\"]}")
check "Tara signs several with Maria's request" "1" "$(echo "$out" | python3 -c "
import sys,json
try: d=json.load(sys.stdin); print(sum(1 for x in d if x.get('signedURL')) if isinstance(d,list) else 0)
except Exception: print(0)")"
out=$(curl -s -X POST "$S/object/list/clinic-photos" "${T[@]}" -H "Content-Type: application/json" -d "{\"prefix\":\"$FAR\"}")
check "Tara lists the folder with Maria's request (at least two names)" "yes" "$(echo "$out" | python3 -c "
import sys,json
try: d=json.load(sys.stdin); print('yes' if isinstance(d,list) and len(d) >= 2 else 'no: ' + str(d)[:80])
except Exception: print('no')")"

# ---- (e) a pro
check "the pro downloads a photo on the pros' board" "200" "$(code "$S/object/authenticated/clinic-photos/$P" -H "apikey: $ANON" -H "Authorization: Bearer $PRO")"
out=$(curl -s -X POST "$S/object/sign/clinic-photos/$P" -H "apikey: $ANON" -H "Authorization: Bearer $PRO" -H "Content-Type: application/json" -d '{"expiresIn":60}')
check "the pro cannot sign a URL" "" "$(echo "$out" | field "['signedURL']")"

# ---- (f) ninety days
sql "update public.clinics set ends_at = now() - interval '90 days 1 minute', starts_at = now() - interval '90 days 1 hour 1 minute' where id = '$OLD';
     update public.clinics set ends_at = now() - interval '89 days 23 hours 59 minutes', starts_at = now() - interval '90 days 59 minutes' where id = '$RECENT';" >/dev/null
P_OLD=$(upload "$TARA" "$OLD" "$TMP/base.jpg" | cut -d' ' -f2- | field "['path']")
P_RECENT=$(upload "$TARA" "$RECENT" "$TMP/base.jpg" | cut -d' ' -f2- | field "['path']")
M_OLD=$(send "old photo" "$OLD" "everyone" "$P_OLD")
check "no token -> 401" "401" "$(code -X POST "$PURGE")"
check "an empty bearer -> 401" "401" "$(code -X POST "$PURGE" -H "Authorization: Bearer ")"
check "a player's token -> 401" "401" "$(code -X POST "$PURGE" -H "Authorization: Bearer $MARIA")"
check "the anon key -> 401" "401" "$(code -X POST "$PURGE" -H "Authorization: Bearer $ANON")"
check "the service role key -> 401 (it is not the purge's credential)" "401" "$(code -X POST "$PURGE" -H "Authorization: Bearer $SERVICE")"
check "the token with one character changed -> 401" "401" "$(code -X POST "$PURGE" -H "Authorization: Bearer ${PURGE_TOKEN%?}x")"
check "after the refusals the old photo is still there" "1" "$(sql "select count(*) from storage.objects where bucket_id = 'clinic-photos' and name = '$P_OLD'")"
out=$(curl -s -w ' %{http_code}' -X POST "$PURGE" -H "Authorization: Bearer $PURGE_TOKEN" | awk '{code=$NF; $NF=""; sub(/ $/, ""); print code " " $0}')
check "PHOTO_PURGE_TOKEN -> 200" "200" "${out%% *}"
check "a photo of a clinic ended 90 days and a minute ago is removed" "0" "$(sql "select count(*) from storage.objects where bucket_id = 'clinic-photos' and name = '$P_OLD'")"
check "  ... and the Storage API no longer serves it" "400" "$(code "$S/object/authenticated/clinic-photos/$P_OLD" -H "apikey: $ANON" -H "Authorization: Bearer $TARA")"
check "a photo of a clinic ended a minute short of 90 days stays" "1" "$(sql "select count(*) from storage.objects where bucket_id = 'clinic-photos' and name = '$P_RECENT'")"
check "the message and its photo_paths stay" "$STAMP old photo|{$P_OLD}" "$(sql "select body || '|' || photo_paths::text from public.clinic_messages where id = '$M_OLD'")"
check "FAR's photos stay" "3" "$(sql "select count(*) from storage.objects where bucket_id = 'clinic-photos' and name in ('$P', '$P_META', '$P_APP0')")"

# ---- cleanup
IFS=',' read -ra D <<< "$CLINIC_DATES"
for d in "${D[@]}"; do IFS='=' read -r id st en <<< "$d"; sql "update public.clinics set starts_at = '$st', ends_at = '$en' where id = '$id'" >/dev/null; done
sql "delete from public.notifications where body like '$STAMP %';
     delete from public.clinic_messages where body like '$STAMP %';" >/dev/null
[ -n "$MADE_REG" ] && sql "delete from public.registrations where id = '$MADE_REG'" >/dev/null
LEFT=$(sql "select coalesce(json_agg(name), '[]') from storage.objects where bucket_id = 'clinic-photos'")
curl -s -o /dev/null -X DELETE "$S/object/clinic-photos" -H "apikey: $SERVICE" -H "Authorization: Bearer $SERVICE" -H "Content-Type: application/json" -d "{\"prefixes\":$LEFT}"
rm -rf "$TMP"

[ "$FAILED" -eq 0 ] && echo "PASS: clinic photos" || echo "FAIL: clinic photos"
exit $FAILED
