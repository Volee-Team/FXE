#!/bin/bash
# clinic_photo_send_race.sh
#
# 20261202000001: a photo is on one message only (photo_in_use), and a
# message never names a photo that a delete in flight is removing. Both are
# checks that read before they write, so each needs a lock to hold across a
# second session. Two orders, each with its own photo on FAR:
#
#   1. Two sends attach one photo. The first holds its transaction open
#      three seconds; the second starts one second later. The advisory lock
#      in send_clinic_message makes the second wait, then its photo_in_use
#      check sees the first message: exactly one message carries the photo.
#      Without the lock both pass the check and both commit.
#   2. Tara deletes a photo (through the Storage API, which sets
#      storage.allow_delete_query) and holds that open three seconds; a send
#      naming it starts one second later. FOR KEY SHARE on the object makes
#      the send wait, then find the row gone: photo_not_found, no message.
#      Without it the send reads the row the delete has not yet committed
#      away and writes a message naming a photo that no longer exists.
#
# The resulting state is asserted, not the error.

set -uo pipefail
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
psql() { docker exec -i "$DB" psql -U postgres -d postgres "$@"; }
TARA=11111111-1111-1111-1111-111111111111
FAR=d0000000-0000-0000-0000-000000000002
STAMP="Photo race $(date +%s)"
P1="$FAR/race-twice-$(date +%s).jpg"
P2="$FAR/race-deleted-$(date +%s).jpg"
TMP=$(mktemp -d)

psql -q -c "insert into storage.objects (bucket_id, name) values ('clinic-photos', '$P1'), ('clinic-photos', '$P2');" >/dev/null

send() { # body, photo, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$TARA","role":"authenticated"}', true);
set local role authenticated;
select (public.send_clinic_message('$FAR', 'everyone', '$1', array['$2'])).id is not null;
select 'sent';
select pg_sleep($3);
commit;
SQL
}

delete_photo() { # photo, seconds to hold the transaction open
  psql -tAq <<SQL 2>&1
begin;
select set_config('request.jwt.claims', '{"sub":"$TARA","role":"authenticated"}', true);
select set_config('storage.allow_delete_query', 'true', true);
select set_config('storage.operation', 'storage.object.delete_many', true);
set local role authenticated;
delete from storage.objects where bucket_id = 'clinic-photos' and name = '$1';
select 'deleted';
select pg_sleep($2);
commit;
SQL
}

carrying() { psql -tAqc "select count(*) from public.clinic_messages where '$1' = any (photo_paths)" | tr -d '[:space:]'; }

# 1. Two sends, one photo.
send "$STAMP 1a" "$P1" 3 > "$TMP/a1" &
A=$!
sleep 1
B1=$(send "$STAMP 1b" "$P1" 0)
wait $A
N1=$(carrying "$P1")

# 2. A delete in flight, then a send.
delete_photo "$P2" 3 > "$TMP/d2" &
D=$!
sleep 1
B2=$(send "$STAMP 2" "$P2" 0)
wait $D
N2=$(carrying "$P2")
LEFT2=$(psql -tAqc "select count(*) from storage.objects where bucket_id = 'clinic-photos' and name = '$P2'" | tr -d '[:space:]')

psql -q -c "delete from public.notifications where body like 'Photo race %';
  delete from public.clinic_messages where body like 'Photo race %';
  select set_config('storage.allow_delete_query', 'true', false);
  delete from storage.objects where bucket_id = 'clinic-photos' and name in ('$P1', '$P2');" >/dev/null
rm -rf "$TMP"

echo "order 1, a second send of one photo: $(echo "$B1" | grep -oE 'sent|photo_in_use|ERROR:.*' | head -1)"
echo "order 2, a send after a delete in flight: $(echo "$B2" | grep -oE 'sent|photo_not_found|ERROR:.*' | head -1)"
FAIL=0
[ "$N1" = "1" ] || { echo "FAIL: order 1 left $N1 messages carrying one photo"; FAIL=1; }
[ "$N2" = "0" ] || { echo "FAIL: order 2 left $N2 message(s) naming a deleted photo"; FAIL=1; }
[ "$LEFT2" = "0" ] || { echo "FAIL: order 2's delete did not happen ($LEFT2 left)"; FAIL=1; }
[ "$FAIL" -eq 0 ] && echo "PASS: one message per photo, and none naming a photo deleted under it"
exit $FAIL
