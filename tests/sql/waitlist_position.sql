-- waitlist_position.sql
--
-- Decision 0064 (20261204000002): a player sees their own place on a
-- clinic's Waitlist, in the order the Waitlist was joined, and nothing else
-- about it. Written from the rule, the expected places worked out by hand:
--
--   Rob joins at T-3h, a canceled entry at T-2h30, Maria at T-2h, Ken at T-1h.
--   Rob is 1, Maria is 2 (the canceled entry does not count), Ken is 3.
--   Rob is moved in: Maria becomes 1, Ken 2, Rob has no place.
--   A row not on the Waitlist has no place (null).
--   A player still sees only their own row, and the view has no column for
--   the Waitlist's length.
--
-- Expected: every row reads PASS.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;

do $$
declare
  MARIA  constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN    constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB    constant uuid := '44444444-4444-4444-4444-444444444444';
  DANA   constant uuid := '66666666-6666-6666-6666-666666666666';
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  KEN_P   constant uuid := 'a0000000-0000-0000-0000-000000000002';
  ROB_P   constant uuid := 'a0000000-0000-0000-0000-000000000003';
  DANA_P  constant uuid := 'a0000000-0000-0000-0000-000000000004';
  c uuid := gen_random_uuid();
  t timestamptz := now();
  rob_reg uuid;
  v text;
begin
  insert into public.clinics (id, name, audience, starts_at, ends_at, member_opens_at, public_opens_at,
                              internal_capacity, status, duration_minutes)
  values (c, 'Probe Waitlist Order', 'coed', t + interval '2 days', t + interval '2 days 1 hour',
          t - interval '3 days', t - interval '2 days', 1, 'published', 60);
  insert into public.registrations (clinic_id, player_id, status, registered_at)
  values (c, ROB_P,   'pool',     t - interval '3 hours'),
         (c, DANA_P,  'canceled', t - interval '150 minutes'),
         (c, MARIA_P, 'pool',     t - interval '2 hours'),
         (c, KEN_P,   'pool',     t - interval '1 hour');
  select id into rob_reg from public.registrations where clinic_id = c and player_id = ROB_P;

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', ROB)::text, true);
  select waitlist_position::text into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('first_to_join_is_1', '1', coalesce(v, 'null'));
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  select waitlist_position::text into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('second_is_2_canceled_not_counted', '2', coalesce(v, 'null'));
  select count(*)::text into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('still_only_her_own_row', '1', v);
  perform set_config('request.jwt.claims', json_build_object('sub', KEN)::text, true);
  select waitlist_position::text into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('third_is_3', '3', coalesce(v, 'null'));
  perform set_config('request.jwt.claims', json_build_object('sub', DANA)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('canceled_has_no_place', 'null', coalesce(v, 'NONE'));

  -- Tara moves Rob in: everyone behind him moves up.
  perform set_config('role', 'postgres', true);
  update public.registrations set status = 'in' where id = rob_reg;
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  select waitlist_position::text into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('moves_up_when_one_ahead_is_moved_in', '1', coalesce(v, 'null'));
  perform set_config('request.jwt.claims', json_build_object('sub', KEN)::text, true);
  select waitlist_position::text into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('last_moves_up_too', '2', coalesce(v, 'null'));
  perform set_config('request.jwt.claims', json_build_object('sub', ROB)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('youre_in_has_no_place', 'null', coalesce(v, 'NONE'));

  perform set_config('role', 'postgres', true);
  -- The one new column, and nothing like a length or a count beside it.
  select string_agg(column_name, ',' order by ordinal_position) into v
    from information_schema.columns
   where table_schema = 'public' and table_name = 'my_registrations'
     and column_name not in ('id','clinic_id','player_id','status','paid','registered_at','invited_at',
                             'responded_at','canceled_at','late_cancel','courtesy_used','player_note');
  insert into _probe_result values ('only_waitlist_position_added', 'waitlist_position', coalesce(v, 'NONE'));
  insert into _probe_result values ('anon_still_cannot_read', 'false',
    has_table_privilege('anon', 'public.my_registrations', 'select')::text);
end $$;

select check_name,
       case when expected = actual then 'PASS' else 'FAIL' end as result,
       expected, actual
  from _probe_result;
rollback;
