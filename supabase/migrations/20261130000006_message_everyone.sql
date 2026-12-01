-- 20261130000006_message_everyone.sql
--
-- Message everyone. John, 2026-11-30: Tara needs to message everyone on the
-- app at once. Until now she could write to one clinic's players
-- (send_clinic_message) or one player (admin_message_player, from the
-- Players tab). Same day, John: she chooses who gets it: members,
-- non-members, or both.
--
-- 1. admin_message_everyone(p_audience, p_body): one notification per
--    account, through notify_account (so each is pushed as well), and the
--    number of accounts told. Admin only (require_admin, first).
-- 2. admin_everyone_count(p_audience): how many accounts that would reach,
--    for the confirmation ("To everyone (N people):"). Admin only.
-- 3. everyone_recipients(p_audience): the one rule both read, so the count
--    Tara is shown and the accounts told cannot drift apart. Internal: no
--    client role may call it (grants_are_explicit.sql names it).
--
-- WHO GETS IT. p_audience is 'members', 'nonmembers' or 'everyone';
-- anything else (null included) raises invalid_audience and writes nothing.
--   * Always out: a deleted account (accounts.deleted_at set) and the sender.
--   * An ACTIVE player is a players row with is_active true. A retired adult
--     and an archived child both have is_active false (archive, never
--     delete: hard rule 4; delete_my_account also sets it false).
--   * 'members':    accounts with at least one active player whose
--                   is_member is true. A member parent with a non-member
--                   child is a member, told once.
--   * 'nonmembers': accounts with at least one active player and no active
--                   player who is a member.
--   * 'everyone':   every account, including one with no active player at
--                   all (a pro or staff account with no player row): such
--                   an account is in 'everyone' only.
--   So 'members' and 'nonmembers' never overlap, and both sit inside
--   'everyone'.
--
-- WHAT EACH NOTIFICATION SAYS. type 'clinic_message', entity_type 'player',
-- exactly as admin_message_player writes with no clinic (20261107000002):
-- the bell shows Tara's body, and a tap opens nothing for a player
-- (NotificationTarget.player resolves only for an admin, and then only to a
-- player with a level request). entity_id is a player the recipient owns:
-- their own adult player, else their first active player, else their first
-- player; NULL for an account with no player at all, which the app reads as
-- a note with nowhere to go (NotificationTarget's init returns nil). The
-- push function opens no thread for 'player' either. Nothing is kept on any
-- clinic: this is a notification only, like the Players tab's one-player
-- message.
--
-- THE BODY. Trimmed of spaces, tabs and line breaks (btrim's default trims
-- only spaces, so a body of blank lines would pass). Empty: message_empty.
-- Over 2000 characters: message_too_long, admin_message_player's cap.
--
-- A RACE WITH DELETION. delete_my_account deletes the account's
-- notifications. A send that read an account just before it was deleted
-- would write one after, onto a deleted account. So the send takes FOR
-- SHARE on each account it tells, in the query that picks them: a deletion
-- already committed is skipped, one in flight is waited for and the row
-- re-checked (deleted_at), and one that starts after waits for the send to
-- commit and then removes what it wrote. Pinned both ways by
-- tests/sql/message_everyone_race.sh.
--
-- AN ACCOUNT WITH NO PLAYER is the one case admin_message_player never
-- meets: its row names entity_type 'player' with entity_id NULL.
-- notification_targets.sql check 5 admits exactly that (a 'player' note
-- with no id, to an account that owns no player), and message_everyone.sql
-- runs check 5's predicate over every row a send writes.

-- ------------------------------------------------------------------ 3
create or replace function public.everyone_recipients(p_audience text)
 returns table (account_id uuid, player_id uuid)
 language plpgsql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
begin
  if p_audience is null or p_audience not in ('members', 'nonmembers', 'everyone') then
    raise exception 'invalid_audience' using errcode = 'P0001';
  end if;

  return query
  select a.id,
         (select p.id from public.players p
           where p.account_id = a.id
           order by (p.kind = 'adult') desc, p.is_active desc, p.created_at, p.id
           limit 1)
    from public.accounts a
   where a.deleted_at is null
     and a.id is distinct from auth.uid()
     and case p_audience
           when 'everyone' then true
           when 'members' then exists (
             select 1 from public.players p
              where p.account_id = a.id and p.is_active and p.is_member)
           when 'nonmembers' then exists (
             select 1 from public.players p
              where p.account_id = a.id and p.is_active)
             and not exists (
             select 1 from public.players p
              where p.account_id = a.id and p.is_active and p.is_member)
         end;
end;
$function$;

revoke all on function public.everyone_recipients(text) from public, anon, authenticated;

-- ------------------------------------------------------------------ 1
create or replace function public.admin_message_everyone(p_audience text, p_body text)
 returns integer
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_body text := btrim(coalesce(p_body, ''), E' \t\r\n');
  v_n    integer := 0;
  r      record;
begin
  perform public.require_admin();
  if p_audience is null or p_audience not in ('members', 'nonmembers', 'everyone') then
    raise exception 'invalid_audience' using errcode = 'P0001';
  end if;
  if v_body = '' then
    raise exception 'message_empty' using errcode = 'P0001';
  end if;
  if length(v_body) > 2000 then
    raise exception 'message_too_long' using errcode = 'P0001';
  end if;

  -- See "A race with deletion" above. The lock is taken by the same query
  -- that picks the recipients, so no account is told without being locked
  -- (the sql-auditor, 2026-11-30: a separate lock statement left a gap for
  -- an account made between the two).
  for r in
    select e.account_id, e.player_id
      from public.everyone_recipients(p_audience) e
      join public.accounts a on a.id = e.account_id
     where a.deleted_at is null
       for share of a
  loop
    perform public.notify_account(r.account_id, 'clinic_message', 'player', r.player_id, v_body);
    v_n := v_n + 1;
  end loop;

  return v_n;
end;
$function$;

revoke all on function public.admin_message_everyone(text, text) from public, anon;
grant execute on function public.admin_message_everyone(text, text) to authenticated;

-- ------------------------------------------------------------------ 2
create or replace function public.admin_everyone_count(p_audience text)
 returns integer
 language plpgsql
 stable
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
begin
  perform public.require_admin();
  return (select count(*) from public.everyone_recipients(p_audience));
end;
$function$;

revoke all on function public.admin_everyone_count(text) from public, anon;
grant execute on function public.admin_everyone_count(text) to authenticated;
