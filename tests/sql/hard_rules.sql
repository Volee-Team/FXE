-- hard_rules.sql
--
-- Three hard rules of CLAUDE.md, attacked (2026-12-28; they had no test of
-- their own):
--   3  every state change is conditional: what ended stays ended, and the
--      second of two answers changes nothing
--   4  archive, never delete: no row about a person, a clinic or money leaves
--   7  a template is copied in: editing it never rewrites a published clinic
--
-- Each has an attack through the real functions, and 3 and 4 a sweep of every
-- function's text, so the next function is covered the day it is written.
--
-- Expected: every row reads PASS.

begin;

create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create temporary table _had (tbl text, id text) on commit drop;
create temporary table _code (fn text, body text) on commit drop;
grant all on _probe_result, _had to authenticated, anon;

-- Every function's text without its comments, on one line.
insert into _code
select p.proname, lower(regexp_replace(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '/\*.*?\*/', '', 'g'), '\s+', ' ', 'g'))
  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind in ('f', 'p');

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  P_MARIA constant uuid := 'a0000000-0000-0000-0000-000000000001';
  P_KEN   constant uuid := 'a0000000-0000-0000-0000-000000000002';
  P_THEO  constant uuid := 'a0000000-0000-0000-0000-000000000008';
  T     constant uuid := 'b0000000-0000-0000-0000-000000000002';
  EVENING constant uuid := 'd0000000-0000-0000-0000-000000000005';
  R_MARIA constant uuid := 'e0000000-0000-0000-0000-000000000001';   -- Response Needed, Evening Coed
  c uuid; r uuid; was jsonb; now_is jsonb; s text; v record; lost text;
begin
  -- ---- 7: the template ------------------------------------------------
  perform set_config('request.jwt.claims', json_build_object('sub', TARA)::text, true);
  perform set_config('role', 'authenticated', true);
  select id into c from public.create_clinic_from_template(T, now() + interval '20 days');
  perform public.publish_clinic(c);

  perform set_config('role', 'postgres', true);
  select to_jsonb(x) into was from public.clinics x where x.id = c;
  insert into _probe_result values ('r7_the_clinic_took_the_template_name', 'Coed Cardio', was->>'name');
  perform set_config('role', 'authenticated', true);
  perform public.admin_upsert_template(T, 'Renamed', 'men', 90, 3, 'Other', 'New words');
  perform public.admin_set_template_archived(T, true);

  perform set_config('role', 'postgres', true);
  select name || ' ' || duration_minutes into s from public.clinic_templates where id = T;
  insert into _probe_result values ('r7_the_edit_did_land', 'Renamed 90', s);
  select to_jsonb(x) into now_is from public.clinics x where x.id = c;
  insert into _probe_result values ('r7_edit_and_archive_change_nothing_published', 'same',
    case when was = now_is then 'same' else now_is::text end);

  perform set_config('role', 'authenticated', true);
  perform public.admin_delete_template(T);
  perform set_config('role', 'postgres', true);
  select to_jsonb(x) into now_is from public.clinics x where x.id = c;
  insert into _probe_result values ('r7_a_deleted_template_leaves_the_clinic', 'same',
    case when was - 'template_id' - 'updated_at' = now_is - 'template_id' - 'updated_at' then 'same' else coalesce(now_is::text, 'GONE') end);

  -- ---- 3: the second answer --------------------------------------------
  -- Tara takes an invitation back; the player's Accept comes a moment later.
  -- (Evening Coed's row joined by herself, so she returns to the Waitlist.)
  perform set_config('role', 'authenticated', true);
  perform public.cancel_invitation(R_MARIA);
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  begin perform public.respond_to_invitation(R_MARIA, true); exception when others then null; end;
  perform set_config('role', 'postgres', true);
  select status::text into s from public.registrations where id = R_MARIA;
  insert into _probe_result values ('r3_accept_after_tara_took_it_back', 'pool', s);

  -- She accepts first; Tara's cancel of the invitation comes second.
  update public.registrations set status = 'response_needed', invited_at = now() where id = R_MARIA;
  perform set_config('role', 'authenticated', true);
  perform public.respond_to_invitation(R_MARIA, true);
  perform set_config('request.jwt.claims', json_build_object('sub', TARA)::text, true);
  begin perform public.cancel_invitation(R_MARIA); exception when others then null; end;
  begin perform public.invite_from_pool(R_MARIA); exception when others then null; end;
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  begin perform public.respond_to_invitation(R_MARIA, false); exception when others then null; end;
  begin perform public.leave_pool(R_MARIA); exception when others then null; end;
  perform set_config('role', 'postgres', true);
  select status::text into s from public.registrations where id = R_MARIA;
  insert into _probe_result values ('r3_nothing_late_undoes_an_accept', 'in', s);

  -- Canceled stays canceled, stamp and all, whoever asks.
  perform set_config('role', 'authenticated', true);
  perform public.cancel_registration(R_MARIA);
  perform set_config('role', 'postgres', true);
  update public.registrations set canceled_at = canceled_at - interval '1 hour' where id = R_MARIA;
  select to_jsonb(x) into was from public.registrations x where x.id = R_MARIA;
  insert into _probe_result values ('r3_it_is_canceled', 'canceled', was->>'status');
  for v in
    select who, call from unnest(array[MARIA, TARA]) who,
      unnest(array['respond_to_invitation(%L, true)', 'respond_to_invitation(%L, false)', 'leave_pool(%L)',
        'cancel_registration(%L)', 'invite_from_pool(%L)', 'cancel_invitation(%L)', 'pro_assign_court(%L, 3::smallint)',
        'admin_set_no_show(%L, true)']) call
  loop
    perform set_config('request.jwt.claims', json_build_object('sub', v.who)::text, true);
    perform set_config('role', 'authenticated', true);
    begin execute format('select public.' || v.call, R_MARIA); exception when others then null; end;
    perform set_config('role', 'postgres', true);
    select to_jsonb(x) into now_is from public.registrations x where x.id = R_MARIA;
    insert into _probe_result values ('r3_canceled_stays: ' || case v.who when TARA then 'Tara ' else 'player ' end || split_part(v.call, '(', 1)
      || case when v.call like '%true)' then ' yes' when v.call like '%false)' then ' no' else '' end,
      'same', case when was = now_is then 'same' else now_is::text end);
  end loop;

  -- ---- 4: nothing is deleted -------------------------------------------
  for v in select c2.relname as t from pg_class c2 join pg_attribute a on a.attrelid = c2.oid and a.attname = 'id'
            where c2.relnamespace = 'public'::regnamespace and c2.relkind = 'r' loop
    execute format('insert into _had select %L, id::text from public.%I', v.t, v.t);
  end loop;

  perform set_config('request.jwt.claims', json_build_object('sub', TARA)::text, true);
  perform set_config('role', 'authenticated', true);
  perform public.place_player(EVENING, P_KEN, 'in');
  perform public.place_player(EVENING, P_THEO, 'pool');
  perform public.set_player_active(P_THEO, false);
  perform public.cancel_clinic(EVENING, null);
  perform set_config('role', 'postgres', true);
  insert into _had select 'registrations', id::text from public.registrations where clinic_id = EVENING on conflict do nothing;
  perform set_config('request.jwt.claims', json_build_object('sub', KEN)::text, true);
  perform set_config('role', 'authenticated', true);
  perform public.delete_my_account();
  perform set_config('role', 'postgres', true);

  select status || case when canceled_at is null then ' without its time' else ' with its time' end into s from public.clinics where id = EVENING;
  insert into _probe_result values ('r4_a_canceled_clinic_is_kept', 'canceled with its time', s);
  select count(*)::text into s from public.registrations where clinic_id = EVENING and player_id in (P_MARIA, P_KEN, P_THEO);
  insert into _probe_result values ('r4_its_people_are_kept', '3', s);
  select (deleted_at is not null)::text into s from public.accounts where id = KEN;
  insert into _probe_result values ('r4_a_deleted_account_is_marked', 'true', s);

  lost := '';
  for v in select distinct tbl from _had order by 1 loop
    execute format('select count(*) from _had h where h.tbl = %L and not exists (select 1 from public.%I x where x.id::text = h.id)', v.tbl, v.tbl) into s;
    if s <> '0' then lost := lost || v.tbl || ' ' || s || '; '; end if;
  end loop;
  insert into _probe_result values ('r4_rows_lost_in_all_that', '', lost);

  -- Maria canceled and Ken's account is gone: two. Theo was on the Waitlist of
  -- a clinic that was canceled, so his own row says pool.
  perform set_config('request.jwt.claims', json_build_object('sub', TARA)::text, true);
  perform set_config('role', 'authenticated', true);
  begin
    select count(*)::text into s from public.registrations_admin where clinic_id = EVENING and status = 'canceled' and canceled_at is not null;
  exception when others then s := sqlerrm; end;
  perform set_config('role', 'postgres', true);
  insert into _probe_result values ('r4_tara_still_sees_her_canceled_people', '2', s);
end $$;

-- ---- 4, for every function ---------------------------------------------
-- What may be deleted, by whom. A new pair here is a decision: a row a person
-- would miss is archived or canceled instead. (admin_delete_template has no
-- screen since templates archive; it goes with the dead code, docs/backlog.md.)
insert into _probe_result
select 'r4_who_deletes_what',
  'admin_delete_template clinic_templates, admin_set_level_approval level_approvals, admin_set_player_note player_notes, '
  || 'admin_set_round_court clinic_round_spots, app_versions_forget_deleted_account app_versions, '
  || 'calendar_feed_forget_deleted_account calendar_feeds, delete_my_account devices, delete_my_account notifications, '
  || 'purge_app_diagnostics app_diagnostics, purge_expired_card_consents card_consents, unregister_device devices',
  coalesce(string_agg(distinct c.fn || ' ' || m[1], ', ' order by c.fn || ' ' || m[1]), 'none')
from _code c, regexp_matches(c.body, 'delete from (?:only )?(?:public\.)?(\w+)', 'g') m;

insert into _probe_result
select 'r4_no_client_may_delete_or_truncate', '0', count(*)::text
from pg_class t, unnest(array['anon', 'authenticated']) who, unnest(array['DELETE', 'TRUNCATE']) what
where t.relnamespace = 'public'::regnamespace and t.relkind in ('r', 'v', 'm', 'p') and has_table_privilege(who, t.oid, what);

-- ---- 3, for every function ---------------------------------------------
-- An UPDATE that sets a status names the status it expects. The one that does
-- not picks its rows by status and locks them in the same statement (`was`,
-- for update), so nobody can change them in between.
create temporary table _status_updates on commit drop as
select c.fn, m[1] as tbl, regexp_replace(m[2], ' returning .*$', '') as stmt
  from _code c, regexp_matches(c.body, '\mupdate (?:only )?(?:public\.)?(\w+)((?: (?:as )?\w+)? set [^;]*);?', 'g') m
 where regexp_replace(m[2], ' returning .*$', '') ~ '( set |, )status = ';

insert into _probe_result
select 'r3_status_set_without_asking_the_old_one',
  'accounts_deleted_cancel_junior junior_dropins',
  coalesce(string_agg(distinct fn || ' ' || tbl, ', ' order by fn || ' ' || tbl), 'none')
from _status_updates
where coalesce(substring(stmt from ' where (.*)$'), '') !~ 'status';

-- The sweep reads text, so it could go blind and pass. Counted by hand on
-- 2026-12-28 from the functions themselves: well over thirty.
insert into _probe_result
select 'r3_the_sweep_sees_the_updates', 'more than 30', case when count(*) > 30 then 'more than 30' else count(*)::text end
from _status_updates;

select check_name, expected, actual, case when actual is not distinct from expected then 'PASS' else 'FAIL' end as result
from _probe_result order by check_name;

rollback;
