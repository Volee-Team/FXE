-- 20261204000002_waitlist_position.sql
--
-- Decision 0064. A player sees their own place on a clinic's Waitlist.
-- A player to Tara, 2026-12-03: "how far back am I on the waitlist for
-- tomorrow? ... telling us how far back on waitlist we are so that either we
-- make other plans or we know that there's a shot"; Tara: "Good feedback
-- agree". John, 2026-12-03: "obv she moves people in order".
--
-- my_registrations gains waitlist_position, last: for a row on the Waitlist
-- (status pool), 1 + the number of that clinic's Waitlist rows that joined
-- before it (registered_at, then id), in the order Tara works through;
-- null for every other row. The view stays owner-run and own-rows-only, so a
-- player learns how many are ahead of them and nothing else: never the
-- Waitlist's length, never who, never the cap or the count in the clinic
-- (hard rule 1, amended for this one number by decision 0064).
--
-- Body of 20261115000001's view, unchanged, plus the last column.

create or replace view public.my_registrations as
  select id, clinic_id, player_id, status, paid, registered_at, invited_at, responded_at, canceled_at,
         late_cancel, courtesy_used, player_note,
         case when r.status = 'pool' then
           1 + (select count(*) from public.registrations o
                 where o.clinic_id = r.clinic_id and o.status = 'pool'
                   and (o.registered_at, o.id) < (r.registered_at, r.id))::int
         end as waitlist_position
    from public.registrations r
   where exists (select 1 from public.players p
                  where p.id = r.player_id and p.account_id = auth.uid() and p.kind = 'adult');

revoke all on public.my_registrations from public, anon, authenticated;
grant select on public.my_registrations to authenticated;
