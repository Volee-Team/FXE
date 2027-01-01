-- grants_are_explicit.sql
--
-- Asserts the PRIVILEGE SURFACE of the whole schema, by enumerating it rather
-- than by naming the objects we happen to remember.
--
-- Origin: 2026-08-16. Upgrading the local Supabase CLI 2.90.0 -> 2.115.0 took
-- `authenticated`'s SELECT on `accounts` and `players` away, because the app
-- had never been granted it: it was inherited from Supabase's bootstrap
-- defaults and every migration since had only revoked from that pile. The whole
-- app broke for every signed-in user, and the same failure had been red in CI
-- for days while the laptop stayed green on the older pinned CLI.
--
-- WHY ENUMERATE. Every other probe here asserts named objects, which can only
-- ever catch problems in the objects someone thought to name. That is the same
-- blind spot as hard rule 9 one level up: `information_hiding.sql` tested the
-- read surface it knew about and could not see a write path through it. So this
-- probe walks `pg_class` and asks a question of EVERY relation in `public`,
-- which means a table added next month is covered before anyone remembers to
-- add it here.
--
-- Two directions, both of which have now bitten this project:
--   TOO WIDE  — anon holding write privileges it was never granted (2026-08-13,
--               anon could delete every clinic through an auto-updatable view).
--   TOO NARROW — the app losing a read it never wrote down (2026-08-16, this).
--
-- Expected: every row reads PASS.

begin;

create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;

-- ----------------------------------------------------- what the app must have
-- The client reads these directly. If any loses its grant the app is broken for
-- every user, silently, because loadProfile swallows the error.
insert into _probe_result
select 'app_can_read_' || t.relname,
       'true',
       has_table_privilege('authenticated', ('public.' || t.relname)::regclass, 'SELECT')::text
from (values ('accounts'), ('players'), ('app_settings'),
             ('clinics_public'), ('my_registrations'), ('my_clinic_messages'),
             ('my_news'), ('clinics_admin'), ('registrations_admin'),
             ('templates_admin'), ('late_requests'),
             ('revenue_by_clinic'), ('revenue_by_segment'), ('payments_ledger')) as t(relname);

-- notifications is read by column, not by table, since 20260923000001: the
-- push audit columns are withheld, so has_table_privilege is false by design.
-- Each column the app selects is asserted instead (push_delivery.sql asserts
-- the two withheld ones).
insert into _probe_result
select 'app_can_read_notifications_' || c, 'true',
       has_column_privilege('authenticated', 'public.notifications'::regclass, c, 'SELECT')::text
from unnest(array['id', 'account_id', 'type', 'entity_type', 'entity_id', 'body', 'created_at', 'read_at']) as c;

-- A recipient may mark their own notification read, and nothing else about it.
insert into _probe_result
select 'notification_read_at_is_self_writable', 'true',
       has_column_privilege('authenticated', 'public.notifications'::regclass, 'read_at', 'UPDATE')::text;
insert into _probe_result
select 'notification_' || c || '_is_NOT_self_writable', 'false',
       has_column_privilege('authenticated', 'public.notifications'::regclass, c, 'UPDATE')::text
from unnest(array['body', 'type', 'account_id', 'entity_id']) as c;

-- A player edits their own contact details. Column-scoped: `role` and `email`
-- are deliberately absent, per hard rule 8.
insert into _probe_result
select 'app_can_edit_own_' || c,
       'true',
       has_column_privilege('authenticated', 'public.accounts'::regclass, c, 'UPDATE')::text
from unnest(array['first_name', 'last_name', 'phone']) as c;

insert into _probe_result
select 'account_' || c || '_is_NOT_self_writable',
       'false',
       has_column_privilege('authenticated', 'public.accounts'::regclass, c, 'UPDATE')::text
from unnest(array['role', 'email', 'id']) as c;

-- ------------------------------------------------- anon holds nothing at all
-- Enumerated, not listed. anon is the publishable key shipped inside the iOS
-- binary; before sign-in it should be able to touch nothing in this schema.
-- TRUNCATE/REFERENCES/TRIGGER are included deliberately: TRUNCATE is a delete
-- with a different name. (REFERENCES and TRIGGER were claimed here and missing
-- from the lists until 2026-09-27; the sql-auditor noticed the comment and the
-- code disagreed.)
insert into _probe_result
select 'anon_has_no_' || lower(p) || '_anywhere',
       '',
       coalesce(string_agg(c.relname, ', ' order by c.relname), '')
from unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) as p
cross join pg_class c
join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
where c.relkind in ('r','v','m','p','f')
  and has_table_privilege('anon', c.oid, p)
group by p;

-- string_agg over zero rows yields no row at all, so a privilege anon holds
-- nowhere produces no assertion rather than a passing one. That is the
-- zero-assertions failure mode the harness was already bitten by in 2026-08-10,
-- reappearing inside a probe. Emit the passing rows explicitly.
insert into _probe_result
select 'anon_has_no_' || lower(p) || '_anywhere', '', ''
from unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) as p
where not exists (
  select 1 from pg_class c
  join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
  where c.relkind in ('r','v','m','p','f') and has_table_privilege('anon', c.oid, p)
);

-- ------------------------------------- which base tables a member can read
-- Enumerated against an allowlist. Every other table is reached through a
-- narrow view or an RPC (hard rule 1), so a new table-level SELECT for
-- authenticated is either deliberate, and this list changes in the same PR,
-- or a leak. Added 2026-09-27 (sql-auditor): granting SELECT on
-- reset_links_issued to authenticated passed the whole suite before this row.
-- notifications is not here because its SELECT is column-level (eight named
-- columns, 20260923000001), which has_table_privilege does not count; nor is
-- payments since 20260927300003 (every column but first_attempted_at).
insert into _probe_result
select 'authenticated_selects_only_these_base_tables',
       'accounts, app_settings, late_requests, players',
       coalesce(string_agg(c.relname, ', ' order by c.relname), '')
from pg_class c
join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
where c.relkind = 'r'
  and has_table_privilege('authenticated', c.oid, 'SELECT');

-- The same question asked of columns (sql-auditor, 2026-09-27): the check
-- above cannot see a column-level grant, so without this one
-- "grant select (court_number) on registrations to authenticated" would pass
-- the whole suite. Every base table where authenticated can read ANY column.
insert into _probe_result
select 'authenticated_selects_columns_only_in_these_base_tables',
       'accounts, app_settings, late_requests, level_approvals, notifications, payments, players',
       coalesce(string_agg(c.relname, ', ' order by c.relname), '')
from pg_class c
join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
where c.relkind = 'r'
  and has_any_column_privilege('authenticated', c.oid, 'SELECT');

-- --------------------------------------------- authenticated writes nothing
-- Every legitimate write goes through a SECURITY DEFINER RPC, which runs as its
-- owner and needs no caller grant. So a table-level write grant on a base table
-- is by definition a hole: it is a path that skips the RPC's authorization,
-- its capacity check, and its price snapshot.
--
-- accounts is excluded because its UPDATE is column-scoped and asserted above.
insert into _probe_result
select 'authenticated_cannot_' || lower(p) || '_base_tables',
       '',
       coalesce(string_agg(c.relname, ', ' order by c.relname), '')
from unnest(array['INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) as p
cross join pg_class c
join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
where c.relkind = 'r'
  and c.relname not in ('accounts', 'notifications')
  and has_table_privilege('authenticated', c.oid, p)
group by p;

insert into _probe_result
select 'authenticated_cannot_' || lower(p) || '_base_tables', '', ''
from unnest(array['INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) as p
where not exists (
  select 1 from pg_class c
  join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
  where c.relkind = 'r' and c.relname not in ('accounts', 'notifications')
    and has_table_privilege('authenticated', c.oid, p)
);

-- The same question asked of columns: has_table_privilege is false for
-- "grant update (paid) on registrations to authenticated", so the rows above
-- cannot see it. Every column of every base table a client may write.
insert into _probe_result
select 'clients_write_only_these_columns',
       'accounts.first_name, accounts.last_name, accounts.phone, notifications.read_at, '
       'players.adult_rating, players.date_of_birth, players.first_name, players.last_name, players.level_note',
       coalesce(string_agg(c.relname || '.' || a.attname, ', ' order by c.relname, a.attname), '')
from pg_class c
join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped
where c.relkind in ('r', 'p')
  and exists (select 1 from unnest(array['anon', 'authenticated']) r, unnest(array['INSERT', 'UPDATE']) p
              where has_column_privilege(r, c.oid, a.attnum, p));

-- MAINTAIN (Postgres 17: VACUUM, ANALYZE, REINDEX, CLUSTER, REFRESH, LOCK
-- TABLE) is a privilege nobody here ever wrote, and hosted had it anyway on
-- accounts, players and news_reads for `authenticated` (found 2026-11-14 by a
-- docs audit reading hosted's ACLs; a fresh local database had none, so this
-- probe could not see it). Checked on every table and view, accounts
-- included, since the write check above leaves accounts out.
insert into _probe_result
select 'authenticated_has_no_maintain_anywhere', '',
       coalesce((select string_agg(c.relname, ', ' order by c.relname)
                 from pg_class c join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
                 where c.relkind in ('r','v','m','p','f') and has_table_privilege('authenticated', c.oid, 'MAINTAIN')), '');

-- What the next object is born with (sql-auditor, 2026-11-14). Hosted's
-- defaults gave anon and authenticated EXECUTE on every new function and
-- SELECT/USAGE/UPDATE on every new sequence; a fresh build gave them UPDATE on
-- new sequences. A sequence a client can UPDATE is a setval() away from
-- breaking an id. Fixed by 20261227000001.
insert into _probe_result
select 'default_privileges_give_clients_nothing', '',
       coalesce((select string_agg(d.defaclobjtype::text || ':' || a.grantee::regrole::text || ':' || a.privilege_type, ', ' order by 1)
                 from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a
                 where d.defaclrole = 'postgres'::regrole
                   and (d.defaclnamespace = 0 or d.defaclnamespace = 'public'::regnamespace)
                   and a.grantee in ('anon'::regrole, 'authenticated'::regrole)), '');

insert into _probe_result
select 'clients_hold_nothing_on_sequences', '',
       coalesce((select string_agg(c.relname || ':' || r, ', ' order by 1)
                 from pg_class c, unnest(array['anon','authenticated']) r
                 where c.relnamespace = 'public'::regnamespace and c.relkind = 'S'
                   and (has_sequence_privilege(r, c.oid, 'USAGE') or has_sequence_privilege(r, c.oid, 'SELECT')
                        or has_sequence_privilege(r, c.oid, 'UPDATE'))), '');

-- Every relation is postgres's, so every revoke in a migration reaches it
-- (a revoke by postgres on another owner's object can fail or do nothing).
insert into _probe_result
select 'public_relations_owned_by_postgres', '',
       coalesce((select string_agg(relname, ', ' order by relname) from pg_class
                 where relnamespace = 'public'::regnamespace and relkind in ('r','v','m','p','f','S')
                   and relowner <> 'postgres'::regrole), '');

-- ------------------------------------------------------- views stay read-only
-- The 2026-08-13 hole in one assertion: a view that is auto-updatable AND
-- carries a write grant is an RLS bypass, because a view without
-- security_invoker executes as its owner. Every view, updatable today or not,
-- and every kind of write: that hole was a delete.
insert into _probe_result
select 'no_view_a_client_can_write_through',
       '',
       coalesce(string_agg(c.relname || ' ' || r || ' ' || p, ', ' order by c.relname, r, p), '')
from pg_class c
join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
cross join unnest(array['anon', 'authenticated']) as r
cross join unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) as p
where c.relkind = 'v'
  and case when p in ('INSERT', 'UPDATE') then has_any_column_privilege(r, c.oid, p)
           else has_table_privilege(r, c.oid, p) end;

-- --------------------------------------------- SECURITY DEFINER search_path
-- An unpinned search_path on a SECURITY DEFINER function lets a caller who can
-- create objects shadow a table name and have it run as the owner.
insert into _probe_result
select 'all_definer_functions_pin_search_path',
       '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
where p.prosecdef
  and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%');

insert into _probe_result
select 'all_definer_functions_pin_search_path', '', ''
where not exists (
  select 1 from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
  where p.prosecdef
    and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')
);

-- --------------------------------------------------- service_role DML
-- Added 2026-09-12 after stripe-setup-intent got "permission denied for
-- table accounts": the PUBLIC revokes had taken service_role's DML with
-- them. The platform's trusted role must hold DML on every table, or every
-- edge function is dead on arrival.
insert into _probe_result
select 'service_role_holds_dml_on_every_table', '',
       coalesce(string_agg(c.relname, ', ' order by c.relname), '')
from pg_class c
join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
where c.relkind in ('r', 'p')
  and not (has_table_privilege('service_role', c.oid, 'SELECT')
       and has_table_privilege('service_role', c.oid, 'INSERT')
       and has_table_privilege('service_role', c.oid, 'UPDATE')
       and has_table_privilege('service_role', c.oid, 'DELETE'));

-- ------------------------------------------------------ function grants
-- Added 2026-09-01, the day the count was 30 of 41 functions executable by
-- anon. Postgres gives PUBLIC EXECUTE on every new function, and "revoke from
-- anon" alone is a no-op while PUBLIC still holds it. The same enumerate-
-- everything approach as the relation checks above: a function added next
-- month is covered before anyone remembers to add it here.

-- 1. anon can call nothing. There is no anonymous feature in this product.
insert into _probe_result
select 'anon_executes_no_public_function', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
where p.prokind = 'f' and has_function_privilege('anon', p.oid, 'EXECUTE');

-- 2. PUBLIC holds EXECUTE on nothing. A null proacl means "default", and the
--    default is PUBLIC EXECUTE, so null counts as open.
insert into _probe_result
select 'public_role_holds_execute_on_no_function', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
where p.prokind = 'f'
  and (p.proacl is null
       or exists (select 1 from aclexplode(p.proacl) a
                  where a.grantee = 0 and a.privilege_type = 'EXECUTE'));

-- 3. Internal helpers stay internal: they only run inside other SECURITY
--    DEFINER functions, as the owner, and a client has no business calling them.
--    (calendar_feed_events, 20260929000003, is the calendar-feed edge
--    function's read, service_role only, like stripe_record_dispute;
--    purge_app_diagnostics, 20261014000002, is the nightly retention job's,
--    like purge_expired_card_consents; clinic_taken, 20261107000003, is the
--    capacity count with Tara's guests in it; reprice_clinic, 20261107000004,
--    the rate and rain-half reprice, with clinic_price_for; junior_waiver_signed,
--    20261118000001, is phase 2's check that a child has signed; the eleven
--    from family_is_member on, 20261203000002, are juniors phase 2's
--    membership, class-date, fee and own-child checks, and
--    junior_signup_covers_dropins, 20261203000003, decision 0063;
--    junior_one_class_fee_taken, 20261228000006, is whether one class was paid;
--    junior_dropin_approved_text, 20261203000004, the words of an approved
--    drop-in; everyone_recipients, 20261130000006, is who Message everyone
--    tells, read by admin_message_everyone and admin_everyone_count;
--    pro_board_messages, 20261202000001, is which messages a pro is told
--    of, read by pro_clinic_messages and can_read_clinic_photo;
--    expired_clinic_photos is the nightly photo purge's list, service_role
--    only; junior_age_range, junior_age_fits and junior_program_approved,
--    20261207000001, read a program's ages and Tara's approval for the
--    functions that list and guard it, decision 0065; junior_program_rank
--    and junior_program_day, 20261207000002, order her programs, 0066;
--    pro_junior_class_locked, 20261210000001, locks a pro's marks on a
--    juniors class Tara has charged, decision 0068; junior_walkin_dropin,
--    20261210000005, the drop-in a known child's walk-in rides on;
--    junior_session_recipients, 20261211000003, who Message the group
--    reaches; court_setting, court_taken_ranges, court_require_member,
--    court_write_lock and court_day_opens, 20261211000005, the court
--    reservations' shared rules, decision 0058;
--    junior_request_alert_allowed, 20261211000004, the cap on a
--    parent's request notices to Tara; payments_price_changed
--    and payments_paid_by_another, 20261223000001, court_require_booker, 20261223000012,
--    junior_dropin_opens_at, 20261226000001, when a drop-in date opens;
--    junior_no_stands, 20261226000002, whether her no to a sign-up still holds, and
--    forget_account_words, 20261223000006, which deletion runs;
--    player_canceled_text and clinic_with_time, 20261228000002 and 3, are
--    sentences several functions share.)
create temporary table _internal_functions on commit drop as
select unnest(array[
  'admin_account_ids', 'notify_account', 'courtesy_available', 'courtesy_cancel_days',
  'card_required', 'double_105_rule_enabled', 'waiver_accepted',
  'purge_expired_card_consents', 'is_105', 'back_to_back_105_opens_at',
  'registration_has_live_fee', 'player_has_live_fee', 'money_rows',
  'stripe_cutover_to_live', 'stripe_record_dispute', 'payments_enabled_at',
  'payment_is_real', 'require_pro_today', 'pro_clinic_locked',
  'registration_set_no_show', 'registration_mark_late_cancel', 'calendar_feed_events',
  'board_share_percent', 'record_app_link_visit', 'clean_player_note',
  'purge_app_diagnostics', 'level_ok', 'clinic_taken', 'reprice_clinic',
  'clinic_price_for', 'follow_membership', 'junior_waiver_signed', 'family_is_member',
  'follow_junior_membership', 'junior_class_starts_at', 'junior_class_ends_at',
  'junior_is_class_date', 'junior_session_dates', 'junior_has_live_fee',
  'junior_fee_state', 'junior_own_child', 'junior_require_waiver',
  'junior_require_card', 'junior_signup_covers_dropins', 'junior_one_class_fee_taken', 'junior_dropin_opens_at', 'junior_dropin_approved_text',
  'everyone_recipients', 'pro_board_messages', 'expired_clinic_photos',
  'junior_age_range', 'junior_age_fits', 'junior_program_approved',
  'junior_program_rank', 'junior_program_day', 'pro_junior_class_locked',
  'junior_walkin_dropin', 'junior_session_recipients', 'junior_request_alert_allowed',
  'court_setting', 'court_taken_ranges', 'court_require_member', 'court_write_lock',
  'court_day_opens', 'court_require_booker', 'payments_price_changed',
  'payments_paid_by_another', 'forget_account_words', 'player_canceled_text',
  'clinic_with_time', 'junior_no_stands', 'resend_failed_pushes'
]) as proname;

insert into _probe_result
select 'internal_helpers_not_callable_by_clients', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
where p.proname in (select proname from _internal_functions)
  and has_function_privilege('authenticated', p.oid, 'EXECUTE');

-- 4. TOO NARROW, the other direction: every function a signed-in client may
--    call is granted explicitly, so a CLI upgrade cannot take it away again.
insert into _probe_result
select 'every_client_rpc_callable_by_authenticated', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
where p.prokind = 'f'
  and p.prorettype <> 'trigger'::regtype
  and p.proname not in (select proname from _internal_functions)
  and not has_function_privilege('authenticated', p.oid, 'EXECUTE');

select
  check_name,
  expected,
  actual,
  case when actual = expected then 'PASS' else 'FAIL' end as result
from _probe_result
order by check_name;

rollback;
