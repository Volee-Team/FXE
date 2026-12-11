-- 20261211000003_text_tara_and_session_message.sql
--
-- Tara's spec of 2026-11-07, section 02 (docs/juniors/spec-2026-11-07.md):
--   "After submitting, show optional Text Tara for Faster Approval. Open a
--    prefilled message in the parent's texting app; the parent presses Send."
--   "School-year rainout: Tara messages the entire group with the makeup date."
-- John's answers, 2026-12-11: the number is one Tara types once on her laptop
-- (A1); the group is every parent with a child signed up or with an approved
-- drop-in still to come, plus every pro (C1).
--
-- 1. tara_text_phone(): the number parents text, for any signed-in account
--    (a parent needs it to fill the To line), null until she sets one. Never
--    anon. Stored in app_settings under 'tara_text_phone', digits only.
-- 2. admin_set_tara_text_phone(p_phone): Tara's. Keeps the digits; 10 digits,
--    or 11 starting with 1 (a US number), else invalid_phone. Empty clears it.
-- 3. junior_session_recipients(p_session): the one rule both the count and
--    the send read, so what she is shown and who is told cannot drift
--    (as everyone_recipients, 20261130000006). Internal.
-- 4. admin_message_junior_session(p_session, p_body) and
--    admin_junior_session_message_count(p_session): Tara's. Her typed body,
--    pass-through, type 'clinic_message', one notice per account. A parent's
--    entity is one of their children on the session; a pro's is a player
--    they own, adult first, or none (as admin_message_everyone does).

-- ------------------------------------------------------------------ 1, 2
create or replace function public.tara_text_phone()
returns text
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select nullif(value, '') from public.app_settings
   where key = 'tara_text_phone' and auth.uid() is not null;
$$;
revoke all on function public.tara_text_phone() from public, anon, authenticated;
grant execute on function public.tara_text_phone() to authenticated;

create or replace function public.admin_set_tara_text_phone(p_phone text)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
begin
  perform public.require_admin();
  if v <> '' and not (length(v) = 10 or (length(v) = 11 and left(v, 1) = '1')) then
    raise exception 'invalid_phone' using errcode = '22023';
  end if;
  insert into public.app_settings (key, value) values ('tara_text_phone', v)
  on conflict (key) do update set value = excluded.value;
  return nullif(v, '');
end;
$$;
revoke all on function public.admin_set_tara_text_phone(text) from public, anon, authenticated;
grant execute on function public.admin_set_tara_text_phone(text) to authenticated;

-- ------------------------------------------------------------------ 3
-- WHO GETS IT. A live account (deleted_at null), never the sender, once:
--   * the account that holds each child signed up (status 'in'), and
--   * the account that holds each child with an approved drop-in whose class
--     date is today or later in New York (one already played is not "still
--     to come"),
--   * every pro.
-- The child's account now (players.account_id), not the booking's: a paid
-- booking keeps the account that paid when a child moves, and the message
-- belongs to whoever has the child (the sql-auditor, 2026-12-11).
-- A draft or canceled session has no group: session_not_live.
create or replace function public.junior_session_recipients(p_session uuid)
returns table (account_id uuid, player_id uuid)
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  s public.junior_sessions;
begin
  select * into s from public.junior_sessions where id = p_session;
  if not found then
    raise exception 'session_not_found' using errcode = 'P0002';
  end if;
  if s.status <> 'published' then
    raise exception 'session_not_live' using errcode = 'P0001';
  end if;
  return query
    select x.account_id, (array_agg(x.player_id order by x.player_id))[1]
      from (
        select p.account_id, g.player_id
          from public.junior_session_signups g
          join public.players p on p.id = g.player_id
         where g.session_id = p_session and g.status = 'in'
        union all
        select p.account_id, d.player_id
          from public.junior_dropins d
          join public.players p on p.id = d.player_id
         where d.session_id = p_session and d.status = 'approved'
           and d.class_date >= public.new_york_date(now())
        union all
        select a.id, (select p.id from public.players p
                       where p.account_id = a.id
                       order by (p.kind = 'adult') desc, p.is_active desc, p.created_at, p.id
                       limit 1)
          from public.accounts a
         where a.role = 'pro'
      ) x
      join public.accounts a on a.id = x.account_id
     where a.deleted_at is null
       and x.account_id is distinct from auth.uid()
     group by x.account_id;
end;
$$;
revoke all on function public.junior_session_recipients(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------ 4
create or replace function public.admin_message_junior_session(p_session uuid, p_body text)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_body text := btrim(coalesce(p_body, ''), E' \t\r\n');
  v_n    integer := 0;
  r      record;
begin
  perform public.require_admin();
  if v_body = '' then
    raise exception 'message_empty' using errcode = 'P0001';
  end if;
  if length(v_body) > 2000 then
    raise exception 'message_too_long' using errcode = 'P0001';
  end if;
  -- The lock is taken by the query that picks the recipients, as
  -- admin_message_everyone does, so no account is told without being locked.
  for r in
    select e.account_id, e.player_id
      from public.junior_session_recipients(p_session) e
      join public.accounts a on a.id = e.account_id
     -- Here as well as in the rule: after waiting on a deletion in flight,
     -- Postgres re-checks only this query's own conditions on the new row.
     where a.deleted_at is null
       for share of a
  loop
    perform public.notify_account(r.account_id, 'clinic_message', 'player', r.player_id, v_body);
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;
revoke all on function public.admin_message_junior_session(uuid, text) from public, anon, authenticated;
grant execute on function public.admin_message_junior_session(uuid, text) to authenticated;

create or replace function public.admin_junior_session_message_count(p_session uuid)
returns integer
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  perform public.require_admin();
  return (select count(*) from public.junior_session_recipients(p_session));
end;
$$;
revoke all on function public.admin_junior_session_message_count(uuid) from public, anon, authenticated;
grant execute on function public.admin_junior_session_message_count(uuid) to authenticated;
