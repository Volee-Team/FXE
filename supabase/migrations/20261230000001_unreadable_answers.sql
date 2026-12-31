-- 20261230000001_unreadable_answers.sql
--
-- A sixth kind of report: 'unreadable', an answer from this server that the app
-- could not read (a renamed or missing field, a status it does not know). Nine
-- times by 2026-12-27 the server was ahead of the app on people's phones, and
-- the phone only said "Couldn't load". Same table, same limits, same
-- retention (decision 0035); the app sends where it stopped, never the answer.
--
-- The body is 20261014000001's, with the one word added.

alter table public.app_diagnostics drop constraint app_diagnostics_kind_check;
alter table public.app_diagnostics add constraint app_diagnostics_kind_check
  check (kind in ('crash', 'hang', 'cpu', 'disk', 'launch', 'unreadable'));

create or replace function public.report_app_diagnostic(
  p_kind        text,
  p_app_version text,
  p_build       text,
  p_os_version  text,
  p_device      text,
  p_payload     jsonb
) returns void
language plpgsql volatile security definer
set search_path = public, pg_temp as $$
declare
  v_id uuid := auth.uid();
  n    int;
begin
  if v_id is null then
    raise exception 'not_authenticated' using errcode = '42501';
  end if;
  if not exists (select 1 from public.accounts where id = v_id and deleted_at is null) then
    raise exception 'account_not_found' using errcode = 'P0002';
  end if;
  if p_kind is null or p_kind not in ('crash', 'hang', 'cpu', 'disk', 'launch', 'unreadable') then
    raise exception 'invalid_kind' using errcode = '22023';
  end if;
  if p_payload is null then
    raise exception 'payload_required' using errcode = '22023';
  end if;
  if octet_length(p_payload::text) > 65536 then
    raise exception 'payload_too_large' using errcode = '22023';
  end if;

  -- One account's reports are counted and written one at a time, so two
  -- calls at once cannot both see 19 and both write.
  perform pg_advisory_xact_lock(hashtextextended('app_diagnostics:' || v_id::text, 0));
  select count(*) into n from public.app_diagnostics
   where account_id = v_id and received_at > now() - interval '24 hours';
  if n >= 20 then
    -- The phone drops this one silently: a crash loop is already visible
    -- in the twenty that landed.
    raise exception 'too_many_reports' using errcode = 'P0001';
  end if;

  insert into public.app_diagnostics (account_id, kind, app_version, build, os_version, device, payload)
  values (v_id, p_kind, left(p_app_version, 100), left(p_build, 100),
          left(p_os_version, 100), left(p_device, 100), p_payload);
end; $$;
revoke all on function public.report_app_diagnostic(text, text, text, text, text, jsonb) from public, anon;
grant execute on function public.report_app_diagnostic(text, text, text, text, text, jsonb) to authenticated;
