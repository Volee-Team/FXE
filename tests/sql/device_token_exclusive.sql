-- device_token_exclusive.sql
--
-- Covers 20261221000001 (register_device, one account per token). Written
-- from the rule, not the function: an APNs token is one phone, so it
-- belongs to the one account that registered it last. Before this rule the
-- key was the pair (account, token), and a phone that one member left
-- without unregistering (sign-out offline, or a session the server ended)
-- kept getting her invitations and messages after the next member signed
-- in on it (audit F1 / S2, 2026-12-21).
--
-- Expected values worked by hand from the rule:
--   Maria registers T and T2. Ken registers T.
--   T: one row, Ken's. T2: one row, Maria's. Ken re-registers T: still one.
--   Ken cannot move Maria's T2 without presenting T2 itself.
--
-- Expected: every row reads PASS.

begin;

create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;

do $$
declare
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  T     constant text := 'probe-shared-phone';
  T2    constant text := 'probe-maria-other-phone';
  n int;
  v text;
begin
  -- ---------------------------------------- Maria registers two phones
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  perform set_config('role', 'authenticated', true);
  perform public.register_device(T);
  perform public.register_device(T2);

  -- -------------------------- Ken signs in on the shared phone, Maria never
  -- signed out there (unregister_device never ran for her).
  perform set_config('request.jwt.claims', json_build_object('sub', KEN)::text, true);
  perform public.register_device(T);

  perform set_config('role', 'postgres', true);
  select count(*) into n from public.devices where apns_token = T;
  insert into _probe_result values ('shared_token_has_one_row', '1', n::text);
  select string_agg(account_id::text, ',') into v from public.devices where apns_token = T;
  insert into _probe_result values ('shared_token_belongs_to_last_registrant', KEN::text, coalesce(v, 'none'));
  select count(*) into n from public.devices where apns_token = T and account_id = MARIA;
  insert into _probe_result values ('previous_account_lost_the_shared_token', '0', n::text);
  select string_agg(account_id::text, ',') into v from public.devices where apns_token = T2;
  insert into _probe_result values ('previous_accounts_other_phone_untouched', MARIA::text, coalesce(v, 'none'));

  -- -------------------------------- Ken re-registers: a no-op, one row
  perform set_config('role', 'authenticated', true);
  perform public.register_device(T);
  perform set_config('role', 'postgres', true);
  select count(*) into n from public.devices where apns_token = T;
  insert into _probe_result values ('reregister_is_one_row', '1', n::text);
  select count(*) into n from public.devices where account_id = KEN;
  insert into _probe_result values ('ken_holds_one_token', '1', n::text);

  -- ------------------- ATTACK: Ken tries to remove Maria's other phone
  perform set_config('role', 'authenticated', true);
  perform public.unregister_device(T2);
  perform public.register_device('probe-ken-second-phone');
  begin
    execute 'delete from public.devices where apns_token = $1' using T2;
    insert into _probe_result values ('direct_delete_denied', 'denied', 'DELETED');
  exception when insufficient_privilege then
    insert into _probe_result values ('direct_delete_denied', 'denied', 'denied');
  end;
  begin
    execute 'update public.devices set account_id = $1 where apns_token = $2' using KEN, T2;
    insert into _probe_result values ('direct_update_denied', 'denied', 'UPDATED');
  exception when insufficient_privilege then
    insert into _probe_result values ('direct_update_denied', 'denied', 'denied');
  end;
  perform set_config('role', 'postgres', true);
  select string_agg(account_id::text, ',') into v from public.devices where apns_token = T2;
  insert into _probe_result values ('other_account_cannot_remove_t2', MARIA::text, coalesce(v, 'none'));

  -- ---------------- the phone goes back to Maria: it follows the last one
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  perform set_config('role', 'authenticated', true);
  perform public.register_device(T);
  perform set_config('role', 'postgres', true);
  select string_agg(account_id::text, ',') into v from public.devices where apns_token = T;
  insert into _probe_result values ('token_moves_back_to_maria', MARIA::text, coalesce(v, 'none'));

  -- --------------------- the table itself: one row per token, enforced
  select count(*) into n from (
    select apns_token from public.devices group by apns_token having count(*) > 1) d;
  insert into _probe_result values ('no_token_held_twice', '0', n::text);
  select count(*) into n
  from pg_index i
  join pg_attribute a on a.attrelid = i.indrelid and a.attnum = i.indkey[0]
  where i.indrelid = 'public.devices'::regclass and i.indisunique
    and i.indnatts = 1 and a.attname = 'apns_token';
  insert into _probe_result values ('unique_index_on_apns_token', '1', n::text);

  -- ---------------------------------------------------------- grants
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
  where ns.nspname = 'public' and p.proname = 'register_device'
    and has_function_privilege('anon', p.oid, 'EXECUTE');
  insert into _probe_result values ('anon_cannot_execute_register_device', '0', n::text);
  select count(*) into n from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
  where ns.nspname = 'public' and p.proname = 'register_device'
    and has_function_privilege('authenticated', p.oid, 'EXECUTE');
  insert into _probe_result values ('authenticated_can_execute_register_device', '1', n::text);
end $$;

select check_name, expected, actual,
       case when actual = expected then 'PASS' else 'FAIL' end as result
from _probe_result order by check_name;

rollback;
