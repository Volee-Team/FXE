-- first_admin.sql: nobody arrives as an admin (20261231000001), whatever email
-- they type; and the step that makes a new club's coach one (clubs/README.md)
-- works, for that account only, and leaves the guard on.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated;

insert into auth.users (id, email, instance_id, aud, role) values
  ('99999999-0000-0000-0000-000000000001', 'fersctennispro@gmail.com', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('99999999-0000-0000-0000-000000000002', 'coach@club.test',          '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');

-- The way the app and the sites do it: signed in, through create_my_account.
do $$
declare v_id uuid;
begin
  foreach v_id in array array['99999999-0000-0000-0000-000000000001', '99999999-0000-0000-0000-000000000002']::uuid[] loop
    perform set_config('request.jwt.claims', json_build_object('sub', v_id)::text, true);
    perform set_config('role', 'authenticated', true);
    perform public.create_my_account('Probe', 'Coach');
    insert into _probe_result values
      ('signs_up_as_a_member_' || right(v_id::text, 1), 'member',
       (select role::text from public.accounts where id = v_id)),
      ('is_no_admin_' || right(v_id::text, 1), 'false', public.is_admin()::text);
    perform set_config('role', 'postgres', true);
  end loop;
end $$;

-- The step in clubs/README.md, word for word but the id.
select set_config('request.jwt.claims', '', true) as signed_out \gset
alter table public.accounts disable trigger guard_account_privilege_columns;
update public.accounts set role = 'admin' where id = '99999999-0000-0000-0000-000000000002' and deleted_at is null;
alter table public.accounts enable trigger guard_account_privilege_columns;

insert into _probe_result values
  ('the_step_makes_the_coach_an_admin', 'admin',
   (select role::text from public.accounts where id = '99999999-0000-0000-0000-000000000002')),
  ('and_nobody_else', 'member',
   (select role::text from public.accounts where id = '99999999-0000-0000-0000-000000000001'));

-- The guard is on again: the other one cannot do the same.
do $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', '99999999-0000-0000-0000-000000000001')::text, true);
  begin
    update public.accounts set role = 'admin' where id = '99999999-0000-0000-0000-000000000001';
  exception when others then null;
  end;
  insert into _probe_result values ('the_guard_is_back_on', 'member',
    (select role::text from public.accounts where id = '99999999-0000-0000-0000-000000000001'));
end $$;

select check_name, expected, actual,
       case when actual = expected then 'PASS' else 'FAIL' end as result
from _probe_result order by check_name;
rollback;
