#!/bin/bash
# deletion_backfill.sh
#
# The last statement of 20261223000006 runs once, on hosted, over accounts
# deleted before it existed. This runs that same statement, read out of the
# migration file, inside a transaction that is rolled back: a member deleted
# earlier, with the words and the waiting late request an old deletion left,
# beside a member who is still here.
#
# From the privacy policy (a deleted member's name, phone and notes go), hard
# rule 4 (the rows stay), and: nobody is told, since nobody did anything.
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
DB=${FXE_DB_CONTAINER:-supabase_db_FXE-Tennis}
STATEMENT=$(sed '1,/^-- tests\/sql\/deletion_backfill.sh runs everything below this line\.$/d' supabase/migrations/20261223000006_deletion_clears_every_word.sql)
[ -n "$STATEMENT" ] || { echo "FAIL: the statement was not found in the migration"; exit 1; }

GOT=$(docker exec -i "$DB" psql -U postgres -d postgres -tAq -v ON_ERROR_STOP=1 2>&1 <<SQL
begin;
alter table public.accounts disable trigger user;
update public.accounts set deleted_at = now() - interval '30 days' where id = '22222222-2222-2222-2222-222222222222';
alter table public.accounts enable trigger user;
insert into public.clinics (id, name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, closes_at, internal_capacity, status)
values ('c1223000-0000-0000-0000-000000000001', 'Backfill', 'coed', now() + interval '2 hours', now() + interval '3 hours', 60,
        now() - interval '9 days', now() - interval '8 days', now() - interval '1 hour', 8, 'published');
insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes, late_cancel, canceled_at, canceled_by, cancel_note)
values ('c1223000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001', 'canceled', 'self', 1800, true, 60, true, now(), '22222222-2222-2222-2222-222222222222', 'in hospital'),
       ('c1223000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000003', 'canceled', 'self', 1800, false, 60, true, now(), '44444444-4444-4444-4444-444444444444', 'flat tyre');
insert into public.late_requests (clinic_id, player_id, message)
values ('c1223000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000001', 'my knee is better'),
       ('c1223000-0000-0000-0000-000000000001', 'a0000000-0000-0000-0000-000000000003', 'room for one?');
delete from public.notifications;
\o /dev/null
$STATEMENT
\o
select string_agg(p.first_name || ' ' || coalesce(r.cancel_note, 'none') || ' ' || l.status || ' ' || coalesce(l.message, 'none'), ' / ' order by p.id)
       || ' / told ' || (select count(*) from public.notifications)
  from public.late_requests l
  join public.players p on p.id = l.player_id
  join public.registrations r on r.clinic_id = l.clinic_id and r.player_id = l.player_id
 where l.clinic_id = 'c1223000-0000-0000-0000-000000000001';
rollback;
SQL
)
WANT="Maria none declined none / Rob flat tyre pending room for one? / told 0"
echo "  want: $WANT"
echo "  got : $GOT"
[ "$GOT" = "$WANT" ] || { echo "FAIL: the backfill did not leave what it should"; exit 1; }
echo "PASS: the backfill clears the deleted member, closes their request, tells nobody and leaves the other member alone"
