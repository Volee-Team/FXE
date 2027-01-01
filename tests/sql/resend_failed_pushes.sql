-- resend_failed_pushes.sql
--
-- Covers 20270101000001. Written from the rule, not from the migration:
--   1. A notification that failed for a passing reason in the last hour is
--      asked for again: no answer on the row, a send that died half way, no
--      answer from Apple, Apple busy or down.
--   2. Nothing else is: delivered, already read, no phone, a dead token, a
--      wrong key, older than an hour, or younger than two minutes (its first
--      call may still be running). Nor is a row about a registration that a
--      newer one has overtaken; two messages about one clinic both are.
--   3. At most 200 a run, the oldest first.
--   4. No push secrets, no requests.
--   5. No client, signed in or not, can call it or see the schedule.
--   6. It is scheduled every five minutes, once.
--
-- Expected: every row reads PASS. Runs as postgres, in a transaction that is
-- rolled back, so neither the vault secrets nor the queued requests survive.

begin;

create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;

do $$
declare
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  PRIYA constant uuid := '55555555-5555-5555-5555-555555555555';
  v_reg uuid; v_clinic uuid; v_other uuid;
  q0 bigint; n int; v text; f regprocedure := 'public.resend_failed_pushes()'::regprocedure; who text;
begin
  -- Only this probe's rows: whatever the database holds is out of the hour.
  update public.notifications set created_at = created_at - interval '2 days'
   where created_at > now() - interval '1 day';
  delete from vault.secrets where name in ('push_function_url', 'push_webhook_secret');

  insert into public.notifications (account_id, type, body, created_at, delivered_at, delivery_error, read_at)
  select MARIA, 'probe_resend', x.name, now() - x.age, x.delivered, x.err, x.seen
    from (values
      ('again: never answered',      interval '10 minutes', null::timestamptz, null,                          null::timestamptz),
      ('again: died half way',       interval '10 minutes', null, 'sending-2026-12-31T10:00:00.000Z',         null),
      ('again: no answer',           interval '10 minutes', null, 'request_failed: connection reset',         null),
      ('again: bare 503',            interval '10 minutes', null, '503',                                      null),
      ('again: bare 500',            interval '10 minutes', null, '500',                                      null),
      ('again: bare 429',            interval '10 minutes', null, '429',                                      null),
      ('again: too many tokens',     interval '10 minutes', null, 'TooManyProviderTokenUpdates',              null),
      ('again: Apple down',          interval '10 minutes', null, 'ServiceUnavailable',                       null),
      ('again: Apple broken',        interval '10 minutes', null, 'InternalServerError',                      null),
      ('again: Apple restarting',    interval '10 minutes', null, 'Shutdown',                                 null),
      ('again: Apple busy',          interval '10 minutes', null, 'TooManyRequests',                          null),
      ('again: our token expired',   interval '10 minutes', null, 'ExpiredProviderToken',                     null),
      ('again: nearly an hour',      interval '59 minutes', null, 'ServiceUnavailable',                       null),
      ('not: delivered',             interval '10 minutes', now(), null,                                      null),
      ('not: read in the app',       interval '10 minutes', null, 'ServiceUnavailable',                       now()),
      ('not: no phone',              interval '10 minutes', null, 'no_device',                                null),
      ('not: dead token',            interval '10 minutes', null, 'BadDeviceToken',                           null),
      ('not: app deleted',           interval '10 minutes', null, 'Unregistered',                             null),
      ('not: wrong key',             interval '10 minutes', null, 'BadEnvironmentKeyInToken',                 null),
      ('not: bare 403',              interval '10 minutes', null, '403',                                      null),
      ('not: rejected key',          interval '10 minutes', null, 'InvalidProviderToken',                     null),
      ('not: no key yet',            interval '10 minutes', null, 'apns_not_configured',                      null),
      ('not: over an hour',          interval '61 minutes', null, 'ServiceUnavailable',                       null),
      ('not: just written',          interval '1 minute',   null, null,                                       null)
    ) x(name, age, delivered, err, seen);

  -- 4. The insert above ran with an empty vault; so does this.
  select coalesce(max(id), 0) into q0 from net.http_request_queue;
  n := public.resend_failed_pushes();
  insert into _probe_result values ('no_secrets_sends_nothing', '0 0',
    n || ' ' || (select count(*) from net.http_request_queue where id > q0));

  -- 1 and 2.
  perform vault.create_secret('http://probe.invalid/functions/v1/push', 'push_function_url');
  perform vault.create_secret('probe-secret-not-real', 'push_webhook_secret');
  select coalesce(max(id), 0) into q0 from net.http_request_queue;
  n := public.resend_failed_pushes();
  insert into _probe_result values ('says_how_many', '13', n::text);
  insert into _probe_result
  select replace(p.body, ' ', '_'), case when p.body like 'again:%' then '1' else '0' end,
         (select count(*) from net.http_request_queue q
           where q.id > q0 and convert_from(q.body, 'UTF8')::jsonb ->> 'notification_id' = p.id::text)::text
    from public.notifications p where p.type = 'probe_resend';
  select string_agg(distinct q.url || ' ' || (q.headers ->> 'X-Push-Secret') || ' ' || q.timeout_milliseconds, ',') into v
    from net.http_request_queue q where q.id > q0;
  insert into _probe_result values ('asks_the_push_function_with_the_secret',
    'http://probe.invalid/functions/v1/push probe-secret-not-real 5000', coalesce(v, ''));

  -- It only asks: the row is the function's to write.
  select count(*) into n from public.notifications
   where type = 'probe_resend' and body like 'again:%' and delivered_at is not null;
  insert into _probe_result values ('marks_nothing_delivered', '0', n::text);

  -- 2. Overtaken. Any registration of the seed will do.
  delete from public.notifications where type = 'probe_resend';
  select g.id, g.clinic_id into v_reg, v_clinic from public.registrations g limit 1;
  select g.id into v_other from public.registrations g where g.clinic_id <> v_clinic limit 1;
  insert into public.notifications (account_id, type, entity_type, entity_id, body, created_at, delivery_error, delivered_at)
  select x.who, x.type, x.etype, x.eid, x.body, now() - x.age, x.err, case when x.err is null then now() end
    from (values
      (MARIA, 'probe_resend',    'registration', v_reg,    'stale: invited, then withdrawn',   interval '20 minutes', 'ServiceUnavailable'),
      (MARIA, 'probe_newer',     'registration', v_reg,    'withdrawn',                        interval '10 minutes', null),
      (KEN,   'probe_resend',    'registration', v_reg,    'stale: in, then clinic canceled',  interval '20 minutes', 'ServiceUnavailable'),
      (KEN,   'clinic_canceled', 'clinic',       v_clinic, 'canceled',                         interval '10 minutes', null),
      (KEN,   'probe_resend',    'registration', v_other,  'sent: another clinic',             interval '20 minutes', 'ServiceUnavailable'),
      (PRIYA, 'probe_resend',    'registration', v_reg,    'sent: the newest of two',          interval '10 minutes', 'ServiceUnavailable'),
      (PRIYA, 'probe_newer',     'registration', v_reg,    'older',                            interval '20 minutes', null),
      (PRIYA, 'probe_resend',    'clinic',       v_clinic, 'sent: first of two messages',      interval '20 minutes', 'ServiceUnavailable'),
      (PRIYA, 'probe_resend',    'clinic',       v_clinic, 'sent: second of two messages',     interval '10 minutes', 'ServiceUnavailable')
    ) x(who, type, etype, eid, body, age, err);
  select coalesce(max(id), 0) into q0 from net.http_request_queue;
  perform public.resend_failed_pushes();
  insert into _probe_result
  select replace(p.body, ' ', '_'), case when p.body like 'sent:%' then '1' else '0' end,
         (select count(*) from net.http_request_queue q
           where q.id > q0 and convert_from(q.body, 'UTF8')::jsonb ->> 'notification_id' = p.id::text)::text
    from public.notifications p where p.type = 'probe_resend';

  -- 3. A message to everyone during an outage.
  delete from public.notifications where type in ('probe_resend', 'probe_newer');
  delete from vault.secrets where name = 'push_function_url';
  insert into public.notifications (account_id, type, body, created_at, delivery_error)
  select MARIA, 'probe_resend', 'bulk ' || g, now() - interval '50 minutes' + g * interval '1 second', 'ServiceUnavailable'
    from generate_series(1, 250) g;
  perform vault.create_secret('http://probe.invalid/functions/v1/push', 'push_function_url');
  select coalesce(max(id), 0) into q0 from net.http_request_queue;
  n := public.resend_failed_pushes();
  insert into _probe_result values ('two_hundred_at_most', '200', n::text);
  select count(*) into n from public.notifications p
    join net.http_request_queue q on q.id > q0 and convert_from(q.body, 'UTF8')::jsonb ->> 'notification_id' = p.id::text
   where p.type = 'probe_resend' and p.body = any (select 'bulk ' || g from generate_series(1, 200) g);
  insert into _probe_result values ('oldest_first', '200', n::text);

  -- 5. Who can reach it.
  foreach who in array array['anon', 'authenticated', 'service_role'] loop
    insert into _probe_result values (who || '_cannot_run_it', 'false', has_function_privilege(who, f, 'EXECUTE')::text);
  end loop;
  foreach who in array array['anon', 'authenticated'] loop
    insert into _probe_result values (who || '_cannot_use_the_schedule', 'false', has_schema_privilege(who, 'cron', 'USAGE')::text);
  end loop;
  select count(*) into n from pg_proc where oid = f and prosecdef
     and exists (select 1 from unnest(coalesce(proconfig, '{}')) x where x like 'search_path=%');
  insert into _probe_result values ('definer_with_pinned_search_path', '1', n::text);

  -- 6. The schedule.
  select string_agg(schedule || ' ' || active || ' ' || username, ',') into v from cron.job where command like '%resend_failed_pushes()%';
  insert into _probe_result values ('every_five_minutes_once', '2-59/5 * * * * true postgres', coalesce(v, 'none'));
  select count(*) into n from cron.job where command like '%cron.job_run_details%' and active;
  insert into _probe_result values ('its_log_is_trimmed', '1', n::text);
end $$;

do $$ begin
  if not exists (select 1 from _probe_result) then raise exception 'resend_failed_pushes: no checks ran'; end if;
end $$;

select check_name, expected, actual,
       case when actual = expected then 'PASS' else 'FAIL' end as result
from _probe_result order by check_name;

rollback;
