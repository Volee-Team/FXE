-- first_admin.sql: who becomes an admin at sign-up (20261231000001), attacked.
-- The rule: only the email in admin_settings.first_admin_email, and only once.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;

-- One new account with this email; answers the role it arrived with.
create function pg_temp.arrives(p_n int, p_email text) returns text language plpgsql as $$
declare v_id uuid := ('99999999-0000-0000-0000-' || lpad(p_n::text, 12, '0'))::uuid;
begin
  insert into auth.users (id, email, instance_id, aud, role)
  values (v_id, p_email, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');
  insert into public.accounts (id, first_name, last_name, email) values (v_id, 'Probe', 'Person', p_email);
  return (select role::text from public.accounts where id = v_id);
end $$;

do $$
declare n int;
begin
  delete from public.admin_settings where key = 'first_admin_email';

  -- No setting: nobody, the old typed-in address included.
  insert into _probe_result values
    ('no_setting_the_old_email_is_a_member', 'member', pg_temp.arrives(1, 'fersctennispro@gmail.com')),
    ('no_setting_anyone_is_a_member',        'member', pg_temp.arrives(2, 'first@club.test'));

  -- An empty setting is no setting.
  insert into public.admin_settings (key, value) values ('first_admin_email', '  ');
  insert into _probe_result values ('blank_setting_blank_email_is_a_member', 'member', pg_temp.arrives(3, ''));
  delete from public.admin_settings where key = 'first_admin_email';

  -- Near misses, while the setting waits for its coach.
  insert into public.admin_settings (key, value) values ('first_admin_email', 'the_coach@club.test');
  insert into _probe_result values
    ('another_email_is_a_member',     'member', pg_temp.arrives(4, 'someone@club.test')),
    ('a_longer_email_is_a_member',    'member', pg_temp.arrives(5, 'xthe_coach@club.test')),
    ('a_longer_ending_is_a_member',   'member', pg_temp.arrives(6, 'the_coach@club.test.evil.test')),
    ('an_underscore_is_not_a_wildcard', 'member', pg_temp.arrives(7, 'theXcoach@club.test'));
  select count(*) into n from public.admin_settings where key = 'first_admin_email';
  insert into _probe_result values ('near_misses_leave_the_setting', '1', n::text);

  -- The coach, typed the way people type their own email.
  insert into _probe_result values ('the_coach_arrives_as_admin', 'admin', pg_temp.arrives(8, 'The_Coach@Club.test'));

  -- Used once: gone, so the same address later is nobody.
  select count(*) into n from public.admin_settings where key = 'first_admin_email';
  insert into _probe_result values ('the_setting_is_used_up', '0', n::text);
  delete from public.accounts where id = '99999999-0000-0000-0000-000000000008';
  delete from auth.users      where id = '99999999-0000-0000-0000-000000000008';
  insert into _probe_result values ('the_same_email_again_is_a_member', 'member', pg_temp.arrives(9, 'the_coach@club.test'));
end $$;

-- A client can neither read who is expected nor name themselves.
insert into _probe_result
select 'no_client_' || lower(p) || '_on_the_setting', 'false',
       (has_table_privilege('authenticated', 'public.admin_settings', p)
        or has_table_privilege('anon', 'public.admin_settings', p))::text
  from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p;
insert into _probe_result values ('no_client_can_call_the_trigger', 'false',
  (has_function_privilege('authenticated', 'public.bootstrap_first_admin()', 'EXECUTE')
   or has_function_privilege('anon', 'public.bootstrap_first_admin()', 'EXECUTE'))::text);

select check_name, expected, actual,
       case when actual = expected then 'PASS' else 'FAIL' end as result
from _probe_result order by check_name;
rollback;
