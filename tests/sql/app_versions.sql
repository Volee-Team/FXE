-- app_versions.sql
--
-- 20261130000005: the required-update gate's minimum, and which app version
-- each account last opened. The rule, as stated before the migration was
-- written (John, 2026-11-30):
--
--   * app_settings.min_app_version exists and is '1.0.0' when it ships, which
--     blocks nobody (the oldest store version is 1.0.0); a member reads it;
--   * report_app_version(p_version, p_build) writes the CALLER's row
--     (auth.uid(), never a parameter): the first report adds one row, a
--     second report changes that row (version, build, seen_at) and adds none;
--     a missing build is allowed; signed out (no uid) is refused
--     (not_authenticated) and a deleted account (account_not_found), and
--     neither lands a row;
--   * a version is 1 to 4 dot-separated numbers in ASCII digits with no
--     leading zero, at most 20 characters; a build the same shape, or null;
--     anything else is refused (invalid_version, invalid_build) and changes
--     nothing: 20 characters lands, 21 is refused, 4 parts land, 5 do not;
--     the table itself refuses a row of another shape;
--   * deleting an account (delete_my_account, a soft delete) removes its
--     row at once, and nobody else's;
--   * no client touches app_versions directly: no privilege of any kind for
--     anon or authenticated, column-level included, RLS on; so a member can
--     neither read it nor write another account's row;
--   * anon executes neither RPC (has_function_privilege: the local image
--     segfaults when a role without EXECUTE calls one, CLAUDE.md);
--   * admin_app_versions() is Tara's: each version with how many live
--     (not deleted) accounts last reported it, newest version first by
--     number (1.0.10 above 1.0.9), and no account, name or email column;
--     a member and a pro are refused (not_authorized).
--
-- Expected values are worked out by hand from the rule above.
--
-- Expected: every row reads PASS.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  PRIYA constant uuid := '55555555-5555-5555-5555-555555555555';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  v text; n int;
  junk text[];
  i int;
begin
  -- ------------------------------------------------ the setting
  select value into v from public.app_settings where key = 'min_app_version';
  insert into _probe_result values ('s1_min_app_version_is_1_0_0', '1.0.0', coalesce(v, 'MISSING'));

  delete from public.app_versions;   -- rolled back; rows below are this probe's

  -- Ken has an old row, so a member's attempts on another account have
  -- something to hit.
  insert into public.app_versions (account_id, app_version, build, seen_at)
  values (KEN, '1.0.3', '18', now() - interval '3 days');

  -- ------------------------------------------------ Maria, signed in
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);

  select value into v from public.app_settings where key = 'min_app_version';
  insert into _probe_result values ('s2_member_reads_the_minimum', '1.0.0', coalesce(v, 'NOTHING'));

  begin
    perform public.report_app_version('1.0.5', '20');
    v := 'landed';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('r1_first_report_lands', 'landed', v);

  perform set_config('role', 'postgres', true);
  select count(*)::text || '|' || coalesce(max(app_version), '') || '|' || coalesce(max(build), '')
    into v from public.app_versions where account_id = MARIA;
  insert into _probe_result values ('r2_one_row_with_what_she_sent', '1|1.0.5|20', v);
  -- Age her row, so the second report can be seen to move seen_at.
  update public.app_versions set seen_at = now() - interval '2 days' where account_id = MARIA;
  perform set_config('role', 'authenticated', true);

  begin
    perform public.report_app_version('1.0.6', '21');
    v := 'landed';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('r3_second_report_lands', 'landed', v);

  perform set_config('role', 'postgres', true);
  select count(*)::text || '|' || coalesce(max(app_version), '') || '|' || coalesce(max(build), '')
         || '|' || coalesce(bool_and(seen_at = now())::text, '')
    into v from public.app_versions where account_id = MARIA;
  insert into _probe_result values ('r4_second_report_updates_the_row_adds_none', '1|1.0.6|21|true', v);
  perform set_config('role', 'authenticated', true);

  -- ------------------------------------------------ junk is refused
  junk := array['', ' 1.0.6', '1.0.6 ', '1.0.6-beta', 'v1.0.6', '1..0', '1.0.', '.1', 'abc',
                '1.0.0.0.0', '1,0,6', '١.٠.٦', 'DROP TABLE accounts', '01.0.6', '1.00.6',
                '1.0.1' || repeat('0', 16)];   -- 21 characters, the right shape
  for i in 1..array_length(junk, 1) loop
    begin
      perform public.report_app_version(junk[i], '21');
      v := 'CALL SUCCEEDED';
    exception when others then v := sqlerrm;
    end;
    insert into _probe_result values ('j1_version_refused_' || i, 'invalid_version', v);
  end loop;
  begin
    perform public.report_app_version(null, '21');
    v := 'CALL SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('j2_null_version_refused', 'invalid_version', v);

  junk := array['', 'abc', '21 ', '21b', '1.2.3.4.5', repeat('9', 21), '021'];
  for i in 1..array_length(junk, 1) loop
    begin
      perform public.report_app_version('1.0.6', junk[i]);
      v := 'CALL SUCCEEDED';
    exception when others then v := sqlerrm;
    end;
    insert into _probe_result values ('j3_build_refused_' || i, 'invalid_build', v);
  end loop;

  perform set_config('role', 'postgres', true);
  select count(*)::text || '|' || max(app_version) || '|' || max(build)
    into v from public.app_versions where account_id = MARIA;
  insert into _probe_result values ('j4_junk_changed_nothing', '1|1.0.6|21', v);
  perform set_config('role', 'authenticated', true);

  -- 20 characters is the edge, and lands.
  begin
    perform public.report_app_version('1.0.1' || repeat('0', 15), repeat('9', 20));
    v := 'landed';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('j5_twenty_characters_land', 'landed', v);
  begin
    perform public.report_app_version('1.2.3.4', '5.6.7.8');
    v := 'landed';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('j6_four_parts_land', 'landed', v);
  perform set_config('role', 'postgres', true);
  select app_version || '|' || build into v from public.app_versions where account_id = MARIA;
  insert into _probe_result values ('j7_four_parts_stored', '1.2.3.4|5.6.7.8', v);
  -- The table's own check, for a row written some other way.
  begin
    update public.app_versions set app_version = '1.0.6-beta' where account_id = MARIA;
    v := 'UPDATE SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('j8_table_refuses_a_bad_version', 'new row for relation "app_versions" violates check constraint "app_versions_app_version_check"', v);
  begin
    update public.app_versions set build = '' where account_id = MARIA;
    v := 'UPDATE SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('j9_table_refuses_a_bad_build', 'new row for relation "app_versions" violates check constraint "app_versions_build_check"', v);
  perform set_config('role', 'authenticated', true);
  -- Back to a real version for the aggregate below.
  perform public.report_app_version('1.0.6', '21');

  -- ------------------------------------------------ the table is closed
  begin
    perform count(*) from public.app_versions;
    v := 'SELECT SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('t1_member_cannot_read_the_table', 'permission denied for table app_versions', v);

  begin
    insert into public.app_versions (account_id, app_version) values (ROB, '9.9.9');
    v := 'INSERT SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('t2_member_cannot_insert_another_accounts_row', 'permission denied for table app_versions', v);

  begin
    update public.app_versions set app_version = '9.9.9' where account_id = KEN;
    v := 'UPDATE SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('t3_member_cannot_update_another_accounts_row', 'permission denied for table app_versions', v);

  begin
    delete from public.app_versions where account_id = KEN;
    v := 'DELETE SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('t4_member_cannot_delete_another_accounts_row', 'permission denied for table app_versions', v);

  perform set_config('role', 'postgres', true);
  select count(*)::text || '|' || coalesce(max(app_version), '') || '|' || coalesce(max(build), '')
    into v from public.app_versions where account_id = KEN;
  insert into _probe_result values ('t5_kens_row_untouched', '1|1.0.3|18', v);
  select count(*) into n from public.app_versions where account_id = ROB;
  insert into _probe_result values ('t6_no_row_for_rob', '0', n::text);

  -- ------------------------------------------------ who may report
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', '{}', true);
  begin
    perform public.report_app_version('1.0.6', '21');
    v := 'CALL SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('w1_no_uid_refused', 'not_authenticated', v);

  -- A deleted account (soft delete, the row stays).
  perform set_config('role', 'postgres', true);
  update public.accounts set deleted_at = now() where id = PRIYA;
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', PRIYA)::text, true);
  begin
    perform public.report_app_version('1.0.6', '21');
    v := 'CALL SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('w2_deleted_account_refused', 'account_not_found', v);

  -- Rob reports 1.0.10, the pro 1.0.6, and a null build is fine.
  perform set_config('request.jwt.claims', json_build_object('sub', ROB)::text, true);
  begin
    perform public.report_app_version('1.0.10', null);
    v := 'landed';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('w3_null_build_lands', 'landed', v);
  perform set_config('request.jwt.claims', json_build_object('sub', CASEY)::text, true);
  perform public.report_app_version('1.0.6', '21');

  perform set_config('role', 'postgres', true);
  select count(*) into n from public.app_versions where account_id = PRIYA;
  insert into _probe_result values ('w4_nothing_landed_for_the_deleted_account', '0', n::text);
  select coalesce(build, 'null') into v from public.app_versions where account_id = ROB;
  insert into _probe_result values ('w5_robs_build_is_null', 'null', coalesce(v, 'NO ROW'));
  select count(*) into n from public.app_versions where account_id is null;
  insert into _probe_result values ('w6_no_row_without_an_account', '0', n::text);

  -- A deleted account's old row is left out of the count: Priya had 1.0.3
  -- before she deleted.
  -- An upsert, so a broken refusal above shows as w4 and a1, not an error.
  insert into public.app_versions (account_id, app_version, build) values (PRIYA, '1.0.3', '16')
  on conflict (account_id) do update set app_version = '1.0.3', build = '16';

  -- ------------------------------------------------ the admin read
  -- Rows now: Maria 1.0.6, Casey 1.0.6, Rob 1.0.10, Ken 1.0.3, Priya 1.0.3
  -- (deleted). By number, newest first: 1.0.10 (1), 1.0.6 (2), 1.0.3 (1).
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', TARA)::text, true);
  begin
    select string_agg(t.app_version || ':' || t.accounts, ',' order by t.o) into v
      from public.admin_app_versions() with ordinality as t(app_version, accounts, o);
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('a1_tara_reads_counts_newest_first', '1.0.10:1,1.0.6:2,1.0.3:1', coalesce(v, 'NO ROWS'));

  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  begin
    perform public.admin_app_versions();
    v := 'CALL SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('a2_member_refused', 'not_authorized', v);

  perform set_config('request.jwt.claims', json_build_object('sub', CASEY)::text, true);
  begin
    perform public.admin_app_versions();
    v := 'CALL SUCCEEDED';
  exception when others then v := sqlerrm;
  end;
  insert into _probe_result values ('a3_pro_refused', 'not_authorized', v);

  -- ------------------------------------------------ deleting an account
  perform set_config('request.jwt.claims', json_build_object('sub', ROB)::text, true);
  perform public.delete_my_account();
  perform set_config('role', 'postgres', true);
  select count(*) into n from public.app_versions where account_id = ROB;
  insert into _probe_result values ('x1_deleting_an_account_removes_its_row', '0', n::text);
  select string_agg(app_version, ',' order by app_version) into v from public.app_versions
   where account_id in (MARIA, KEN, CASEY);
  insert into _probe_result values ('x2_other_rows_stay', '1.0.3,1.0.6,1.0.6', coalesce(v, 'NONE'));

  perform set_config('role', 'postgres', true);
end $$;

-- ------------------------------------------------ privileges, by enumeration
insert into _probe_result
select 'g1_no_client_privilege_on_the_table', '',
       coalesce(string_agg(r || ':' || p, ',' order by r, p), '')
from unnest(array['anon', 'authenticated']) as r
cross join unnest(array['SELECT', 'INSERT', 'UPDATE', 'REFERENCES', 'DELETE', 'TRUNCATE', 'TRIGGER']) as p
where case when p in ('SELECT', 'INSERT', 'UPDATE', 'REFERENCES')
           then has_any_column_privilege(r, 'public.app_versions', p)
           else has_table_privilege(r, 'public.app_versions', p) end;

insert into _probe_result values ('g2_rls_is_on', 'true',
  (select relrowsecurity::text from pg_class where oid = 'public.app_versions'::regclass));
insert into _probe_result values ('g3_no_client_policy', '0',
  (select count(*)::text from pg_policy where polrelid = 'public.app_versions'::regclass));

insert into _probe_result values ('g4_anon_cannot_report', 'false',
  has_function_privilege('anon', 'public.report_app_version(text, text)', 'EXECUTE')::text);
insert into _probe_result values ('g5_anon_cannot_read_counts', 'false',
  has_function_privilege('anon', 'public.admin_app_versions()', 'EXECUTE')::text);
insert into _probe_result values ('g6_signed_in_clients_call_both', 'true|true',
  has_function_privilege('authenticated', 'public.report_app_version(text, text)', 'EXECUTE')::text || '|' ||
  has_function_privilege('authenticated', 'public.admin_app_versions()', 'EXECUTE')::text);
insert into _probe_result values ('g7_anon_reads_no_settings', 'false',
  has_table_privilege('anon', 'public.app_settings', 'SELECT')::text);
insert into _probe_result values ('g8_members_read_settings', 'true',
  has_table_privilege('authenticated', 'public.app_settings', 'SELECT')::text);

-- The account is never an argument; definer with a pinned search_path.
insert into _probe_result values ('g9_no_account_parameter', 'p_version,p_build',
  (select array_to_string(proargnames, ',') from pg_proc
    where oid = 'public.report_app_version(text, text)'::regprocedure));
insert into _probe_result values ('g10_definer_with_pinned_search_path', 'true|true|true',
  (select bool_and(prosecdef)::text || '|' ||
          bool_and(exists (select 1 from unnest(coalesce(proconfig, '{}')) c where c like 'search_path=%'))::text || '|' ||
          (count(*) = 2)::text from pg_proc
    where oid in ('public.report_app_version(text, text)'::regprocedure,
                  'public.admin_app_versions()'::regprocedure)));

-- What the admin read returns: a version and a count, nothing about a person.
insert into _probe_result values ('g11_admin_result_is_version_and_count', 'accounts,app_version',
  (select string_agg(a.name, ',' order by a.name)
     from pg_proc p, unnest(p.proargnames, p.proargmodes) as a(name, mode)
    where p.oid = 'public.admin_app_versions()'::regprocedure and a.mode = 't'));

insert into _probe_result values ('g12_account_fk_cascades', 'c',
  (select confdeltype::text from pg_constraint
    where conrelid = 'public.app_versions'::regclass and contype = 'f'));

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
