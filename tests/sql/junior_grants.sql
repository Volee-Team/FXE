-- junior_grants.sql
--
-- Juniors phase 2 (decision 0063, 20261203000002 and its review 20261203000003): what each role can do,
-- enumerated, never assumed (hard rule 11). has_*_privilege, never a call:
-- the local image segfaults when a role without EXECUTE calls a function.
--
--   g1  No client privilege of any kind on the five new tables, RLS on.
--   g2  anon executes none of the new functions; PUBLIC holds none.
--   g3  authenticated executes exactly the client functions (each checks
--       the caller itself), and none of the internal helpers or triggers.
--   g4  The new payments columns and clinics.junior_program_id are not
--       readable by a client; the old apps' reads are unchanged.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;

-- g1
insert into _probe_result
select 'g1a_no_client_privilege_on_new_tables', '',
       coalesce(string_agg(r.role || ':' || t || ':' || pr, ', ' order by 1), '')
  from unnest(array['junior_sessions', 'junior_session_skips', 'junior_session_signups',
                    'junior_session_absences', 'junior_dropins', 'junior_session_no_shows']) t,
       unnest(array['anon', 'authenticated']) r(role),
       unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER']) pr
 where has_table_privilege(r.role, 'public.' || t, pr);
insert into _probe_result
select 'g1b_rls_on_every_new_table', '6',
       count(*)::text from pg_class c
 where c.relnamespace = 'public'::regnamespace and c.relrowsecurity
   and c.relname in ('junior_sessions', 'junior_session_skips', 'junior_session_signups',
                     'junior_session_absences', 'junior_dropins', 'junior_session_no_shows');

-- The client functions and the internal ones, by name.
create temporary table _fn (name text, client boolean) on commit drop;
insert into _fn values
  ('admin_save_junior_session', true), ('admin_publish_junior_session', true), ('admin_cancel_junior_session', true),
  ('admin_add_session_skip', true), ('admin_remove_session_skip', true), ('admin_add_to_session', true),
  ('admin_cancel_signup', true), ('admin_set_signup_price', true), ('admin_set_dropin_price', true),
  ('admin_decide_dropin', true), ('admin_set_dropin_no_show', true), ('admin_charge_junior_signup', true),
  ('admin_charge_junior_dropin', true), ('admin_junior_sessions', true), ('admin_junior_session_roster', true),
  ('admin_junior_dropins', true), ('admin_junior_session_days', true), ('admin_set_clinic_program', true),
  ('admin_junior_clinic_programs', true), ('junior_sessions_for_child', true), ('junior_sign_up', true),
  ('junior_cant_attend', true), ('junior_request_dropins', true), ('junior_cancel_dropin', true),
  ('my_junior_bookings', true), ('junior_clinics_for_child', true), ('remove_my_child', true),
  ('admin_junior_fees_to_follow_up', true), ('admin_junior_fees_not_charged', true), ('junior_signup_covers_dropins', false), ('junior_membership_follows', false),
  ('family_is_member', false), ('follow_junior_membership', false), ('junior_class_starts_at', false),
  ('junior_class_ends_at', false), ('junior_is_class_date', false), ('junior_session_dates', false),
  ('junior_has_live_fee', false), ('junior_fee_state', false), ('junior_own_child', false),
  ('junior_require_waiver', false), ('junior_require_card', false), ('junior_dropin_opens_at', false),
  ('payments_refund_inherits_parent', false), ('payments_sync_junior_paid', false),
  ('junior_membership_from_family', false), ('sync_family_membership', false),
  ('guard_junior_program_approval', false), ('accounts_deleted_cancel_junior', false),
  -- Sign up first, Tara answers after (decision 0073, 20261226000002).
  ('admin_decide_signup', true), ('admin_junior_signup_requests', true), ('junior_cancel_signup', true), ('junior_no_stands', false),
  -- Every child's waiver in one read (20261228000010).
  ('admin_child_waivers', true), ('admin_set_program_shown_ages', true),
  -- One class, one fee (20261228000006).
  ('junior_one_class_fee_taken', false),
  -- The pros' juniors week (decision 0068, 20261210000001).
  ('pro_junior_week', true), ('pro_set_junior_no_show', true), ('pro_junior_class_locked', false);

insert into _probe_result
select 'g0_every_listed_function_exists', '59',
       count(*)::text from _fn f
 where exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = f.name);

-- g2
insert into _probe_result
select 'g2a_anon_executes_none', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
  from pg_proc p join _fn f on f.name = p.proname
 where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'EXECUTE');
insert into _probe_result
select 'g2b_public_holds_none', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
  from pg_proc p join _fn f on f.name = p.proname
 where p.pronamespace = 'public'::regnamespace
   and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a
                                     where a.grantee = 0 and a.privilege_type = 'EXECUTE'));

-- g3
insert into _probe_result
select 'g3a_client_functions_granted', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
  from pg_proc p join _fn f on f.name = p.proname and f.client
 where p.pronamespace = 'public'::regnamespace and not has_function_privilege('authenticated', p.oid, 'EXECUTE');
insert into _probe_result
select 'g3b_internal_functions_not_granted', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
  from pg_proc p join _fn f on f.name = p.proname and not f.client
 where p.pronamespace = 'public'::regnamespace and has_function_privilege('authenticated', p.oid, 'EXECUTE');
-- Every SECURITY DEFINER function pins its search_path.
insert into _probe_result
select 'g3c_definer_functions_pin_search_path', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
  from pg_proc p join _fn f on f.name = p.proname
 where p.pronamespace = 'public'::regnamespace and p.prosecdef
   and not exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%');

-- g4
insert into _probe_result
select 'g4a_new_columns_not_client_readable', '',
       coalesce(string_agg(r.role || ':' || x.t || '.' || x.c, ', ' order by 1), '')
  from (values ('payments', 'junior_signup_id'), ('payments', 'junior_dropin_id'),
               ('clinics', 'junior_program_id')) x(t, c),
       unnest(array['anon', 'authenticated']) r(role)
 where has_column_privilege(r.role, 'public.' || x.t, x.c, 'SELECT');

select check_name, expected, actual,
  case when actual = expected then 'PASS' else 'FAIL' end as result
from _probe_result
order by check_name;

rollback;
