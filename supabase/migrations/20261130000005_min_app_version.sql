-- 20261130000005_min_app_version.sql
--
-- A required-update gate, and which app version each account last opened.
--
-- John, 2026-11-30: when a release fixes something players must have, old
-- app versions need to be made to update. THE GATE TRIGGERS ONLY WHEN
-- min_app_version IS RAISED, and it is raised only for a release players
-- must have, never for an ordinary quality-of-life release.
--
-- 1. app_settings.min_app_version, '1.0.0' today. That blocks nobody: the
--    oldest version ever in the store is 1.0.0. The app (1.0.5 and later)
--    reads it after sign-in and on each return to the front; a version below
--    it, compared number by number (1.0.10 is above 1.0.9, a missing part is
--    0), shows a full-screen "Please update" with a button to the App Store.
--    A read that fails, or a value that is not a version, blocks nobody.
--    The apps before 1.0.5 do not read it, so raising it never reaches them.
--
--    RAISING IT LATER is one line in a new migration, once the required
--    build is live in the App Store (not merely submitted, or nobody can
--    update to it):
--
--      update app_settings set value = '1.0.6' where key = 'min_app_version';
--
--    authenticated already holds SELECT on app_settings (granted in
--    20260802000002, which made the table; checked against the local
--    database 2026-11-30, and pinned by grants_are_explicit.sql). anon holds nothing, so the gate runs only
--    once someone is signed in, which is fine: members stay signed in.
--
-- 2. app_versions: one row per account, the version and build it last
--    reported, and when. It answers "how many people are still on 1.0.3"
--    before raising the minimum. Closed to clients (hard rule 11): written
--    only through report_app_version, read only as counts through
--    admin_app_versions. A version string is not personal, but the row
--    says which account had it, so no client reads a row. Deleting an
--    account (accounts.deleted_at, a soft delete) removes its row at once,
--    by a trigger, as devices go: a "last seen" time is a device record,
--    not the history hard rule 4 keeps. ON DELETE CASCADE covers only a
--    hard delete.
--
-- After the sql-auditor (2026-11-30): a leading zero is refused, so one
-- version cannot be counted under two spellings (1.0.6 and 01.00.06); the
-- table checks the same shape as the function, so a row written another way
-- cannot break the admin read's numeric sort; and a report takes the
-- account row FOR SHARE, so it cannot land after a deletion that committed
-- while it ran (app_versions_race.sh).
--
-- Pinned by tests/sql/app_versions.sql.

insert into public.app_settings (key, value)
values ('min_app_version', '1.0.0')
on conflict (key) do update set value = excluded.value;

create table public.app_versions (
  account_id  uuid primary key references public.accounts(id) on delete cascade,
  app_version text not null check (char_length(app_version) <= 20
                                   and app_version ~ '^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){0,3}$'),
  build       text check (char_length(build) <= 20
                          and build ~ '^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){0,3}$'),
  seen_at     timestamptz not null default now()
);

alter table public.app_versions enable row level security;
-- Supabase's default privileges give a new table ALL to anon and
-- authenticated: revoke first. No policy: with RLS on and no grant, nothing
-- reaches a client either way.
revoke all on table public.app_versions from public, anon, authenticated;
grant select, insert, update, delete on table public.app_versions to service_role;

-- The phone's one write: the caller's own row, auth.uid(), never a parameter.
-- A version or build is 1 to 4 dot-separated numbers in ASCII digits, no
-- leading zero, at most 20 characters; a build may be null. Anything else
-- is refused, not trimmed.
create or replace function public.report_app_version(p_version text, p_build text)
returns void
language plpgsql volatile security definer
set search_path = public, pg_temp as $$
declare
  v_id uuid := auth.uid();
begin
  if v_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if p_version is null or char_length(p_version) > 20
     or p_version !~ '^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){0,3}$' then
    raise exception 'invalid_version' using errcode = '22023';
  end if;
  if p_build is not null and (char_length(p_build) > 20
     or p_build !~ '^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){0,3}$') then
    raise exception 'invalid_build' using errcode = '22023';
  end if;
  -- FOR SHARE waits for a deletion in flight (its UPDATE of deleted_at) and
  -- then reads the committed row, and a deletion that starts after waits for
  -- this report, so its trigger sees the row and removes it.
  perform 1 from public.accounts where id = v_id and deleted_at is null for share;
  if not found then
    raise exception 'account_not_found' using errcode = 'P0002';
  end if;

  insert into public.app_versions (account_id, app_version, build, seen_at)
  values (v_id, p_version, p_build, now())
  on conflict (account_id) do update
    set app_version = excluded.app_version,
        build       = excluded.build,
        seen_at     = excluded.seen_at;
end; $$;
revoke all on function public.report_app_version(text, text) from public, anon;
grant execute on function public.report_app_version(text, text) to authenticated;

-- Tara's read: each version and how many live accounts last reported it,
-- newest version first by number. Counts only, no account.
create or replace function public.admin_app_versions()
returns table (app_version text, accounts bigint)
language plpgsql stable security definer
set search_path = public, pg_temp as $$
begin
  perform public.require_admin();
  return query
    select v.app_version, count(*)
      from public.app_versions v
      join public.accounts a on a.id = v.account_id and a.deleted_at is null
     group by v.app_version
     order by string_to_array(v.app_version, '.')::numeric[] desc, v.app_version;
end; $$;
revoke all on function public.admin_app_versions() from public, anon;
grant execute on function public.admin_app_versions() to authenticated;

-- Deleting an account removes its row at once. One trigger covers every path
-- that sets deleted_at, as app_diagnostics_forget_deleted_account does.
create or replace function public.app_versions_forget_deleted_account()
returns trigger
language plpgsql security definer
set search_path = public, pg_temp as $$
begin
  delete from public.app_versions where account_id = new.id;
  return new;
end; $$;
-- Trigger functions get no EXECUTE grant: Postgres checks it at CREATE
-- TRIGGER, not when the trigger fires (20260902000001).
revoke all on function public.app_versions_forget_deleted_account() from public, anon, authenticated;

create trigger app_versions_forget_deleted_account
  after update of deleted_at on public.accounts
  for each row
  when (new.deleted_at is not null)
  execute function public.app_versions_forget_deleted_account();
