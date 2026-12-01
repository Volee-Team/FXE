-- message_everyone.sql
--
-- 20261130000006. John, 2026-11-30: Tara messages everyone on the app at
-- once, and chooses who: members, non-members, or both.
--
-- The rule, as stated (expected values below are worked out from it by
-- hand, not read off the function):
--   * deleted accounts and the sender are never told;
--   * an active player is players.is_active (an archived child is not);
--   * 'members': an account with at least one active member player;
--   * 'nonmembers': an account with at least one active player, none of
--     them a member;
--   * 'everyone': every account, one with no active player included;
--   * each account told once; anything else as the audience is
--     invalid_audience; an empty body or one over 2000 characters is
--     refused; only Tara may send or count; anon may call neither.
--
-- Fixtures, made here (labels are what the rows below print):
--   M   a member: one active member adult
--   N   a non-member: one active non-member adult
--   P   a pro with no player at all
--   MC  a member adult with an active non-member child (a member, once)
--   NA  a non-member adult with an ARCHIVED member child (a non-member)
--   AR  only an archived member adult (no active player: everyone only)
--   D   deleted, with an active member adult (never)
--
-- Expected: every row reads PASS.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;
create temporary table _fx (label text, account_id uuid, player_id uuid) on commit drop;

-- Runs one statement as the current role; 'ok', or the error's own words.
create function pg_temp.try(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return sqlerrm;
end $$;

create function pg_temp.act_as(p_account uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_account)::text, true);
  perform set_config('role', 'authenticated', true);
end $$;

create function pg_temp.as_owner() returns void language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
end $$;

-- The fixture labels told with one body, sorted; '' when none.
create function pg_temp.told(p_body text) returns text language sql as $$
  select coalesce(string_agg(f.label, ',' order by f.label), '')
    from _fx f where exists (select 1 from public.notifications n
                              where n.account_id = f.account_id and n.body = p_body)
$$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  acct  uuid;
  aud   text;
  msg   text;
  cnt   int;
  sent  int;
  n     int;
  before_n int;
  v     text;
  long_body text := repeat('x', 2001);
begin
  -- -------------------------------------------------------------- fixtures
  for v, acct in select * from (values
      ('M',  'fe000000-0000-0000-0000-000000000001'::uuid),
      ('N',  'fe000000-0000-0000-0000-000000000002'::uuid),
      ('P',  'fe000000-0000-0000-0000-000000000003'::uuid),
      ('MC', 'fe000000-0000-0000-0000-000000000004'::uuid),
      ('NA', 'fe000000-0000-0000-0000-000000000005'::uuid),
      ('AR', 'fe000000-0000-0000-0000-000000000006'::uuid),
      ('D',  'fe000000-0000-0000-0000-000000000007'::uuid)) fx
  loop
    insert into auth.users (id, email, instance_id, aud, role)
    values (acct, lower(v) || '@everyone.probe.test', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');
    insert into public.accounts (id, first_name, last_name, email, role)
    values (acct, 'Probe', v, lower(v) || '@everyone.probe.test',
            case when v = 'P' then 'pro' else 'member' end::account_role);
    insert into _fx values (v, acct, null);
  end loop;

  -- The adults (P has none). The adult is the player each row names.
  insert into public.players (id, account_id, kind, first_name, last_name, is_member, is_active, gender)
  values
    ('fe000000-0000-0000-0000-0000000000a1', 'fe000000-0000-0000-0000-000000000001', 'adult', 'Probe', 'M',  true,  true,  'female'),
    ('fe000000-0000-0000-0000-0000000000a2', 'fe000000-0000-0000-0000-000000000002', 'adult', 'Probe', 'N',  false, true,  'male'),
    ('fe000000-0000-0000-0000-0000000000a4', 'fe000000-0000-0000-0000-000000000004', 'adult', 'Probe', 'MC', true,  true,  'female'),
    ('fe000000-0000-0000-0000-0000000000a5', 'fe000000-0000-0000-0000-000000000005', 'adult', 'Probe', 'NA', false, true,  'male'),
    ('fe000000-0000-0000-0000-0000000000a6', 'fe000000-0000-0000-0000-000000000006', 'adult', 'Probe', 'AR', true,  false, 'female'),
    ('fe000000-0000-0000-0000-0000000000a7', 'fe000000-0000-0000-0000-000000000007', 'adult', 'Probe', 'D',  true,  true,  'male');
  -- MC's child is active and not a member; NA's child is a member, archived.
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth, is_member, is_active, gender)
  values ('fe000000-0000-0000-0000-000000000004', 'junior', 'Child', 'MC', date '2016-04-01', false, true,  'male'),
         ('fe000000-0000-0000-0000-000000000005', 'junior', 'Child', 'NA', date '2015-04-01', true,  false, 'female');
  update _fx set player_id = ('fe000000-0000-0000-0000-0000000000a' || substr(account_id::text, 36, 1))::uuid
   where label <> 'P';
  update public.accounts set deleted_at = now() where id = 'fe000000-0000-0000-0000-000000000007';

  -- ------------------------------------------------- each audience, sent
  for aud, v in select * from (values
      ('members',    'M,MC'),
      ('nonmembers', 'N,NA'),
      ('everyone',   'AR,M,MC,N,NA,P')) a
  loop
    msg := 'Probe everyone ' || aud;
    perform pg_temp.act_as(TARA);
    cnt  := public.admin_everyone_count(aud);
    sent := public.admin_message_everyone(aud, '  ' || msg || E'\n');
    perform pg_temp.as_owner();

    insert into _probe_result values (aud || '_tells_exactly_these_fixtures', v, pg_temp.told(msg));
    insert into _probe_result values (aud || '_returns_the_count_shown', cnt::text, sent::text);
    select count(*) into n from public.notifications where body = 'Probe everyone ' || aud;
    insert into _probe_result values (aud || '_one_row_per_account_returned', sent::text, n::text);
    select count(*) - count(distinct account_id) into n from public.notifications where body = 'Probe everyone ' || aud;
    insert into _probe_result values (aud || '_no_account_told_twice', '0', n::text);
    select count(*) into n from public.notifications
     where body = 'Probe everyone ' || aud and account_id = 'fe000000-0000-0000-0000-000000000004';
    insert into _probe_result values (aud || '_member_with_nonmember_child_told_at_most_once', 'true', (n <= 1)::text);
    select count(*) into n from public.notifications
     where body = 'Probe everyone ' || aud and account_id in (TARA, 'fe000000-0000-0000-0000-000000000007');
    insert into _probe_result values (aud || '_not_the_sender_nor_deleted', '0', n::text);
    select coalesce(string_agg(distinct type || '/' || coalesce(entity_type, 'null'), ','), '') into v
      from public.notifications where body = 'Probe everyone ' || aud;
    insert into _probe_result values (aud || '_type_and_entity', 'clinic_message/player', v);
  end loop;

  -- The pro is in 'everyone' alone; the member parent once in 'members'.
  select count(*) into n from public.notifications
   where account_id = 'fe000000-0000-0000-0000-000000000004' and body = 'Probe everyone members';
  insert into _probe_result values ('member_with_nonmember_child_told_once', '1', n::text);

  -- Each row names a player its recipient owns: the adult; none for P.
  select coalesce(string_agg(f.label || '=' || case when n2.entity_id is null then 'null'
                                                    when n2.entity_id = f.player_id then 'own adult'
                                                    else 'other' end, ',' order by f.label), '') into v
    from _fx f join public.notifications n2 on n2.account_id = f.account_id
   where n2.body = 'Probe everyone everyone';
  insert into _probe_result values ('everyone_entity_is_the_recipients_adult',
    'AR=own adult,M=own adult,MC=own adult,N=own adult,NA=own adult,P=null', v);
  select count(*) into n from public.notifications nt
   where nt.body like 'Probe everyone %' and nt.entity_id is not null
     and not exists (select 1 from public.players p where p.id = nt.entity_id and p.account_id = nt.account_id);
  insert into _probe_result values ('no_row_names_someone_elses_player', '0', n::text);

  -- notification_targets.sql check 5, verbatim, over every row sent here:
  -- each points at something its recipient may open, or is the no-player
  -- note (the sql-auditor, 2026-11-30: P's row broke check 5 before it
  -- admitted that case).
  select count(*) into n from public.notifications nt
   where nt.body like 'Probe everyone %'
     and not (
         (nt.entity_type = 'clinic' and exists (select 1 from public.clinics c where c.id = nt.entity_id))
      or (nt.entity_type = 'registration' and exists (
            select 1 from public.registrations r join public.players p on p.id = r.player_id
             where r.id = nt.entity_id
               and (p.account_id = nt.account_id
                    or exists (select 1 from public.accounts a where a.id = nt.account_id and a.role = 'admin'))))
      or (nt.entity_type = 'player' and exists (
            select 1 from public.players p
             where p.id = nt.entity_id
               and (p.account_id = nt.account_id
                    or exists (select 1 from public.accounts a where a.id = nt.account_id and a.role = 'admin'))))
      or (nt.entity_type = 'player' and nt.entity_id is null
          and not exists (select 1 from public.players p where p.account_id = nt.account_id)));
  insert into _probe_result values ('every_row_meets_notification_targets_check5', '0', n::text);

  -- Nothing kept on any clinic: a notification only.
  select count(*) into n from public.clinic_messages where body like 'Probe everyone %';
  insert into _probe_result values ('nothing_kept_on_a_clinic', '0', n::text);

  -- The whole partition, against the seed as well as the fixtures:
  -- everyone = every live account but Tara; members + non-members + the
  -- accounts with no active player = everyone.
  select count(*) into n from public.accounts where deleted_at is null and id <> TARA;
  select count(*) into cnt from public.notifications where body = 'Probe everyone everyone';
  insert into _probe_result values ('everyone_is_every_live_account_but_the_sender', n::text, cnt::text);
  select (select count(*) from public.notifications where body = 'Probe everyone members')
       + (select count(*) from public.notifications where body = 'Probe everyone nonmembers')
       + (select count(*) from public.accounts a
           where a.deleted_at is null and a.id <> TARA
             and not exists (select 1 from public.players p where p.account_id = a.id and p.is_active))
    into n;
  insert into _probe_result values ('members_plus_nonmembers_plus_no_player_is_everyone', cnt::text, n::text);

  -- ------------------------------------------- refusals, nothing written
  select count(*) into before_n from public.notifications;
  perform pg_temp.act_as(TARA);
  insert into _probe_result values ('invalid_audience_refused', 'invalid_audience',
    pg_temp.try($q$select public.admin_message_everyone('all', 'Probe everyone bad')$q$));
  insert into _probe_result values ('audience_is_case_sensitive', 'invalid_audience',
    pg_temp.try($q$select public.admin_message_everyone('Members', 'Probe everyone bad')$q$));
  insert into _probe_result values ('null_audience_refused', 'invalid_audience',
    pg_temp.try($q$select public.admin_message_everyone(null, 'Probe everyone bad')$q$));
  insert into _probe_result values ('count_invalid_audience_refused', 'invalid_audience',
    pg_temp.try($q$select public.admin_everyone_count('non-members')$q$));
  insert into _probe_result values ('empty_body_refused', 'message_empty',
    pg_temp.try($q$select public.admin_message_everyone('everyone', E'  \n\t ')$q$));
  insert into _probe_result values ('null_body_refused', 'message_empty',
    pg_temp.try($q$select public.admin_message_everyone('everyone', null)$q$));
  insert into _probe_result values ('body_over_2000_refused', 'message_too_long',
    pg_temp.try(format('select public.admin_message_everyone(%L, %L)', 'everyone', long_body)));
  perform pg_temp.act_as(MARIA);
  insert into _probe_result values ('a_member_cannot_send', 'not_authorized',
    pg_temp.try($q$select public.admin_message_everyone('everyone', 'Probe everyone member')$q$));
  insert into _probe_result values ('a_member_cannot_count', 'not_authorized',
    pg_temp.try($q$select public.admin_everyone_count('everyone')$q$));
  perform pg_temp.act_as('fe000000-0000-0000-0000-000000000003');
  insert into _probe_result values ('a_pro_cannot_send', 'not_authorized',
    pg_temp.try($q$select public.admin_message_everyone('everyone', 'Probe everyone pro')$q$));
  insert into _probe_result values ('a_pro_cannot_count', 'not_authorized',
    pg_temp.try($q$select public.admin_everyone_count('members')$q$));
  perform pg_temp.as_owner();
  select count(*) into n from public.notifications;
  insert into _probe_result values ('refusals_wrote_nothing', before_n::text, n::text);

  -- Exactly 2000 characters is allowed (the cap is "over 2000").
  perform pg_temp.act_as(TARA);
  insert into _probe_result values ('body_of_2000_sent', 'ok',
    pg_temp.try(format('select public.admin_message_everyone(%L, %L)', 'members', repeat('y', 2000))));
  perform pg_temp.as_owner();
end $$;

-- ----------------------------------------------------------- who may call
-- has_function_privilege, never a call: the local image segfaults when a
-- role without EXECUTE calls a function (CLAUDE.md, known defect).
insert into _probe_result values
  ('anon_cannot_send', 'false', has_function_privilege('anon', 'public.admin_message_everyone(text, text)', 'EXECUTE')::text),
  ('anon_cannot_count', 'false', has_function_privilege('anon', 'public.admin_everyone_count(text)', 'EXECUTE')::text),
  ('signed_in_may_call_send', 'true', has_function_privilege('authenticated', 'public.admin_message_everyone(text, text)', 'EXECUTE')::text),
  ('signed_in_may_call_count', 'true', has_function_privilege('authenticated', 'public.admin_everyone_count(text)', 'EXECUTE')::text),
  ('no_client_calls_the_recipient_rule', 'false',
   (has_function_privilege('authenticated', 'public.everyone_recipients(text)', 'EXECUTE')
    or has_function_privilege('anon', 'public.everyone_recipients(text)', 'EXECUTE'))::text),
  ('send_is_security_definer', 'true',
   (select prosecdef::text from pg_proc where oid = 'public.admin_message_everyone(text, text)'::regprocedure));

-- Exact comparison only. The harness's usual substring rule (an expected
-- value with a letter passes inside a longer actual) would pass 'M,MC'
-- inside 'AR,M,MC,N,NA,P'; every expected error here is the exact sqlerrm.
select check_name, expected, actual,
       case when actual is not distinct from expected then 'PASS' else 'FAIL' end as result
from _probe_result;
rollback;
