-- A notification that failed for a passing reason is sent again.
--
-- The push function already tries three times inside two seconds. When Apple,
-- pg_net or the function itself is down for longer, the row kept its error and
-- nobody looked at it again: the person had only the bell. John, 2026-12-31:
-- "fix notifications".
--
-- Every five minutes resend_failed_pushes() posts the last hour's unsent rows
-- to the same function again. After an hour a row is left alone: a late "a spot
-- opened" is worse than none, and the bell still has it.
--
-- Sent again: no outcome on the row (the call never arrived), a send that died
-- half way, no answer from Apple, Apple busy or down. Not sent again: no_device
-- and every answer that would be the same next time (a dead token, a wrong
-- key), a row the person has already read in the app, and a row about a
-- registration that a newer one has overtaken: "a spot opened" must not land
-- after the notice that took the spot back, or after the clinic was canceled.
--
-- Nobody gets one twice: the function skips a row with delivered_at, lets one
-- call at a time send a row, and gives Apple the row's id as the collapse id.
--
-- pg_cron, not a GitHub schedule: GitHub runs ours every five hours or so
-- (docs/backlog.md). With no push secrets in the vault (local, CI) it does
-- nothing, like the trigger.
--
-- Undo: select cron.unschedule('resend-failed-pushes');
--       select cron.unschedule('trim-cron-log');
--       drop function public.resend_failed_pushes();

create extension if not exists pg_cron with schema pg_catalog;

create or replace function public.resend_failed_pushes()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_url    text;
  v_secret text;
  v_sent   integer := 0;
  r        record;
begin
  select decrypted_secret into v_url
    from vault.decrypted_secrets where name = 'push_function_url' limit 1;
  select decrypted_secret into v_secret
    from vault.decrypted_secrets where name = 'push_webhook_secret' limit 1;
  if coalesce(v_url, '') = '' or coalesce(v_secret, '') = '' then
    return 0;
  end if;

  for r in
    select n.id
      from public.notifications n
     where n.delivered_at is null
       and n.read_at is null
       -- Two minutes: the first call and its own tries are over by then.
       and n.created_at between now() - interval '1 hour' and now() - interval '2 minutes'
       and (n.delivery_error is null
            or n.delivery_error like 'sending-%'          -- the function's claim() refuses one still being sent
            or n.delivery_error like 'request_failed%'
            or n.delivery_error ~ '^5[0-9][0-9]$'
            or n.delivery_error in ('429', 'TooManyRequests', 'TooManyProviderTokenUpdates',
                                    'InternalServerError', 'ServiceUnavailable', 'Shutdown',
                                    'ExpiredProviderToken'))
       -- Overtaken. Only rows about one registration: two messages about the
       -- same clinic both stand.
       and not (n.entity_type = 'registration' and exists (
             select 1 from public.notifications m
              where m.account_id = n.account_id
                and m.created_at > n.created_at
                and ((m.entity_type = 'registration' and m.entity_id = n.entity_id)
                     or (m.type = 'clinic_canceled' and m.entity_id =
                           (select g.clinic_id from public.registrations g where g.id = n.entity_id)))))
     order by n.created_at
     -- A message to everyone is about 500 rows. At most 200 a run, so Apple
     -- coming back is not met by all of them at once.
     limit 200
  loop
    perform net.http_post(
      url                  := v_url,
      headers              := jsonb_build_object('Content-Type', 'application/json',
                                                 'X-Push-Secret', v_secret),
      body                 := jsonb_build_object('notification_id', r.id),
      timeout_milliseconds := 5000
    );
    v_sent := v_sent + 1;
  end loop;
  return v_sent;
end;
$$;

comment on function public.resend_failed_pushes() is
  'Every five minutes (pg_cron): asks the push edge function again for the last '
  'hour''s rows that failed for a passing reason. Returns how many.';

revoke all on function public.resend_failed_pushes() from public, anon, authenticated, service_role;

-- cron.schedule with a name replaces the job of that name. From minute 2, so
-- it never starts at Thursday 8:00 or Friday noon with every sign-up.
select cron.schedule('resend-failed-pushes', '2-59/5 * * * *', 'select public.resend_failed_pushes()');
-- pg_cron keeps a row per run for ever.
select cron.schedule('trim-cron-log', '17 7 * * *',
  $$delete from cron.job_run_details where end_time < now() - interval '7 days'$$);
