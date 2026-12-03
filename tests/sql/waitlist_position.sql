-- waitlist_position.sql
--
-- Decision 0064 (20261204000002): a player sees their own place on a
-- clinic's Waitlist, in the order the Waitlist was joined. Written from the
-- rule, the expected places worked out by hand. Clinic c:
--
--   Priya  Response Needed  T-4h      (not on the Waitlist: never counted)
--   Rob    Waitlist         T-3h      id ...09
--   Dana   Canceled         T-2h30    id ...08  (never counted)
--   Maria  Waitlist         T-2h      id ...07
--   Casey  Waitlist         T-1h30    id ...05  } the same moment: the lower
--   Lena   Waitlist         T-1h30    id ...06  } id is ahead
--   Ken    Waitlist         T-1h      id ...01
--
-- and Theo on another clinic's Waitlist at T-5h (never counted here).
-- The ids run opposite to the join order, so ordering by id alone is wrong
-- on every row. Places: Rob 1, Maria 2, Casey 3, Lena 4, Ken 5.
-- Rob is moved in: Maria 1, Casey 2, Lena 3, Ken 4; Rob has no place.
-- Tara puts Rob back: he keeps his first spot, 1; Ken is 5 again.
--
-- What a place does reveal (the sql-auditor, 2026-12-03): the newest
-- joiner's place is the Waitlist's length. Pinned, so no doc can claim
-- otherwise; whether Tara accepts it is question 188.
--
-- Expected: every row reads PASS.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;

do $$
declare
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  DANA  constant uuid := '66666666-6666-6666-6666-666666666666';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  LENA  constant uuid := '88888888-8888-8888-8888-888888888888';
  c  uuid := gen_random_uuid();
  c2 uuid := gen_random_uuid();
  t timestamptz := now();
  v text;
begin
  insert into public.clinics (id, name, audience, starts_at, ends_at, member_opens_at, public_opens_at,
                              internal_capacity, status, duration_minutes)
  values (c,  'Probe Waitlist Order', 'coed', t + interval '2 days', t + interval '2 days 1 hour',
          t - interval '3 days', t - interval '2 days', 1, 'published', 60),
         (c2, 'Probe Waitlist Other', 'coed', t + interval '2 days', t + interval '2 days 1 hour',
          t - interval '3 days', t - interval '2 days', 1, 'published', 60);
  insert into public.registrations (id, clinic_id, player_id, status, registered_at)
  values ('b0000000-0000-0000-0000-0000000000f0', c,  'a0000000-0000-0000-0000-000000000005', 'response_needed', t - interval '4 hours'),
         ('b0000000-0000-0000-0000-000000000009', c,  'a0000000-0000-0000-0000-000000000003', 'pool',     t - interval '3 hours'),
         ('b0000000-0000-0000-0000-000000000008', c,  'a0000000-0000-0000-0000-000000000004', 'canceled', t - interval '150 minutes'),
         ('b0000000-0000-0000-0000-000000000007', c,  'a0000000-0000-0000-0000-000000000001', 'pool',     t - interval '2 hours'),
         ('b0000000-0000-0000-0000-000000000005', c,  'a0000000-0000-0000-0000-000000000006', 'pool',     t - interval '90 minutes'),
         ('b0000000-0000-0000-0000-000000000006', c,  'a0000000-0000-0000-0000-000000000007', 'pool',     t - interval '90 minutes'),
         ('b0000000-0000-0000-0000-000000000001', c,  'a0000000-0000-0000-0000-000000000002', 'pool',     t - interval '1 hour'),
         ('b0000000-0000-0000-0000-0000000000f1', c2, 'a0000000-0000-0000-0000-000000000008', 'pool',     t - interval '5 hours');

  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', ROB)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('first_to_join_is_1', '1', coalesce(v, 'NONE'));
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('second_is_2_canceled_not_counted', '2', coalesce(v, 'NONE'));
  select count(*)::text into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('still_only_her_own_row', '1', v);
  perform set_config('request.jwt.claims', json_build_object('sub', CASEY)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('same_moment_lower_id_is_ahead', '3', coalesce(v, 'NONE'));
  perform set_config('request.jwt.claims', json_build_object('sub', LENA)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('same_moment_higher_id_is_behind', '4', coalesce(v, 'NONE'));
  perform set_config('request.jwt.claims', json_build_object('sub', KEN)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('last_is_5', '5', coalesce(v, 'NONE'));
  insert into _probe_result values ('newest_joiners_place_is_the_length', '5', coalesce(v, 'NONE'));
  perform set_config('request.jwt.claims', json_build_object('sub', DANA)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('canceled_has_no_place', 'null', coalesce(v, 'NONE'));
  perform set_config('request.jwt.claims', json_build_object('sub', '55555555-5555-5555-5555-555555555555')::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('response_needed_has_no_place', 'null', coalesce(v, 'NONE'));

  -- Tara moves Rob in: everyone behind him moves up.
  perform set_config('role', 'postgres', true);
  update public.registrations set status = 'in' where id = 'b0000000-0000-0000-0000-000000000009';
  perform set_config('role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('moves_up_when_one_ahead_is_moved_in', '1', coalesce(v, 'NONE'));
  perform set_config('request.jwt.claims', json_build_object('sub', KEN)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('last_moves_up_too', '4', coalesce(v, 'NONE'));
  perform set_config('request.jwt.claims', json_build_object('sub', ROB)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('youre_in_has_no_place', 'null', coalesce(v, 'NONE'));

  -- Tara puts Rob back on the Waitlist through her own move: he keeps the
  -- spot he first joined in, so he is 1 again and everyone behind him moves
  -- back one (Tara, 2026-12-03: "old spot", question 189).
  perform set_config('request.jwt.claims', json_build_object('sub', '11111111-1111-1111-1111-111111111111')::text, true);
  perform public.place_player(c, 'a0000000-0000-0000-0000-000000000003', 'pool');
  perform set_config('request.jwt.claims', json_build_object('sub', ROB)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('put_back_keeps_old_place', '1', coalesce(v, 'NONE'));
  perform set_config('request.jwt.claims', json_build_object('sub', KEN)::text, true);
  select coalesce(waitlist_position::text, 'null') into v from public.my_registrations where clinic_id = c;
  insert into _probe_result values ('behind_him_moves_back_one', '5', coalesce(v, 'NONE'));

  perform set_config('role', 'postgres', true);
  -- Every column the view had, in order, then the one new column and nothing else.
  select string_agg(column_name, ',' order by ordinal_position) into v
    from information_schema.columns
   where table_schema = 'public' and table_name = 'my_registrations';
  insert into _probe_result values ('columns_exactly',
    'id,clinic_id,player_id,status,paid,registered_at,invited_at,responded_at,canceled_at,late_cancel,courtesy_used,player_note,waitlist_position',
    coalesce(v, 'NONE'));
  insert into _probe_result values ('anon_still_cannot_read', 'false',
    has_table_privilege('anon', 'public.my_registrations', 'select')::text);
end $$;

select check_name,
       case when expected = actual then 'PASS' else 'FAIL' end as result,
       expected, actual
  from _probe_result;
rollback;
