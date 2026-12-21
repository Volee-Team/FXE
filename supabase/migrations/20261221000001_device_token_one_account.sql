-- 20261221000001_device_token_one_account.sql
--
-- One phone's push token belongs to one account: the account that
-- registered it last (audit F1 and S2, 2026-12-21).
--
-- An APNs token identifies one app install on one phone. Until now
-- register_device upserted on (account_id, apns_token), so a token could
-- sit on two accounts at once. That happens whenever a session ends without
-- unregister_device running: a sign-out with no signal (the app clears the
-- session anyway), or a session the server ended, which Tara's reset link
-- does ("signs the member out everywhere") and on which the app never calls
-- signOut. The next member to sign in on that phone registered the same
-- token, the old row stayed, and the push function, which sends to every
-- token of the recipient, put the first member's invitations, Tara's
-- one-player messages and cancel notices on the second member's lock
-- screen. Hard rule 1 says hiding is the database's job; this was the
-- database handing one member's traffic to another member's phone.
--
-- What changes
-- * A unique constraint on devices.apns_token: at most one row per token,
--   enforced by the table, not only by the function.
-- * register_device upserts on the token instead of the pair. A token
--   already held by another account moves to the caller in the same
--   statement. The caller's other tokens are untouched (they are other
--   rows). unregister_device is unchanged.
--
-- Why the constraint and not only a delete in the function. The audit's
-- smallest fix was "delete the token from every other account, then
-- upsert". That is right for one caller and wrong for two at once: Maria's
-- and Ken's calls both delete (neither sees the other's uncommitted row),
-- both insert, and two rows survive. With the constraint the second insert
-- waits on the first, then finds the conflict and takes the row over, so
-- two registrations at once end with exactly one row, owned by whichever
-- committed last. The delete then has nothing left to do, so there is none.
-- The conflict target must be the token: kept on (account_id, apns_token),
-- the second caller would get a unique_violation on the new constraint
-- instead of taking the token. The primary key stays as it is (no rename,
-- nothing that reads it changes). One case still raises: two calls at once
-- from the SAME account with the same new token can get 23505 on
-- devices_pkey (both pass the arbiter check before either commits). The
-- row that survives is still the right one, and the app registers again at
-- its next launch, so the error costs nothing.
--
-- Why moving another account's row is safe in a SECURITY DEFINER function.
-- The caller can only move a token by presenting it, and a token is never
-- readable by any client: devices has no client privilege at all (revoked
-- 20260902000003, pinned by push_devices.sql), and the push function reads
-- it with the service key. A token is 32 random bytes from Apple, so the
-- only way to hold one is to be running the app on that phone, and that is
-- exactly the person who should get its notifications. Presenting a token
-- is what a phone proves. A caller who cannot present a token cannot touch
-- it: unregister_device still deletes only the caller's own rows.
--
-- Existing duplicates. Hosted may already hold a token on more than one
-- account (that is the bug). The constraint cannot be added until each
-- token has one row, so first every row is deleted for which a newer row
-- with the same token exists, newer meaning a later updated_at, ties broken
-- by account_id so the result is the same on every run. updated_at is set
-- by every register_device call and the app registers on every launch, so
-- the newest row is the account that last opened the app on that phone:
-- the one the rule says owns it. The deleted rows are push addresses that
-- were delivering to the wrong person; nothing else references devices.
-- If the kept row is not the account really signed in on that phone, that
-- account's next launch registers the token again and takes it.
--
-- Before `supabase db push`, the operator:
--   1. Counts, read only, how many rows the cleanup will delete:
--        select count(*) - count(distinct apns_token) from public.devices;
--   2. If that is not 0, saves those rows to a file OUTSIDE the repo (they
--      are push tokens: never commit them), e.g. with psql's \copy of:
--        select d.* from public.devices d join public.devices newer
--          on newer.apns_token = d.apns_token
--         and (newer.updated_at, newer.account_id) > (d.updated_at, d.account_id);
--      Undo is re-inserting those rows after dropping the constraint.
--
-- The delete and the constraint run in one DO block under an ACCESS
-- EXCLUSIVE lock, so no register_device call can insert a second row for a
-- token between the cleanup and the ALTER. tests/sql/device_token_dedupe.sh
-- runs this file over planted duplicates.
--
-- register_device is the body from 20260902000003 with only the lines
-- marked "-- one account" changed. Grants re-stated, hard rule 11.

do $$
begin
  lock table public.devices in access exclusive mode;

  delete from public.devices d
   using public.devices newer
   where newer.apns_token = d.apns_token
     and (newer.updated_at, newer.account_id) > (d.updated_at, d.account_id);

  alter table public.devices
    add constraint devices_apns_token_key unique (apns_token);
end
$$;

create or replace function public.register_device(p_token text, p_platform text default 'ios')
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare v_uid uuid := auth.uid(); v_token text := btrim(coalesce(p_token, ''));
begin
  if v_uid is null then
    raise exception 'register_device: not authenticated' using errcode = '42501';
  end if;
  if v_token = '' then
    raise exception 'register_device: token required' using errcode = '22023';
  end if;
  if not exists (select 1 from public.accounts a where a.id = v_uid) then
    raise exception 'register_device: no account' using errcode = '42501';
  end if;
  insert into public.devices (account_id, apns_token, platform, updated_at)
  values (v_uid, v_token, coalesce(nullif(btrim(p_platform), ''), 'ios'), now())
  on conflict (apns_token) do update                                    -- one account
    set account_id = excluded.account_id,                               -- one account
        updated_at = now(), platform = excluded.platform;
end;
$$;

comment on function public.register_device(text, text) is
  'Ties an APNs token to the calling account, and to no other: a token held by another account moves to the caller. Account is auth.uid(), never a parameter.';

revoke all on function public.register_device(text, text) from public, anon, authenticated;
grant execute on function public.register_device(text, text) to authenticated;
