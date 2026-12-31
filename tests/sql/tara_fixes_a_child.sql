-- tara_fixes_a_child.sql
--
-- 20261228000013. The rules, written before the code:
--   1. Once a child's waiver is signed the parent cannot change the birthday,
--      and Tara can. The signature still says what was signed.
--   2. Nobody else can use hers: a parent, on their own child, is refused and
--      the child is unchanged. A signed-out caller has no way to call it.
--   3. A birthday in the future or more than 100 years back is refused, for
--      the parent adding, the parent editing, and Tara. 100 years ago to the
--      day is allowed.
--   4. Hers never touches an adult, a removed child or a blank name, and
--      never makes two of one child.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;

do $$
declare
  TARA    constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA   constant uuid := '22222222-2222-2222-2222-222222222222';
  CASEY   constant uuid := '77777777-7777-7777-7777-777777777777';   -- the seeded pro
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  kid uuid; twin uuid; gone uuid; err text; v text; before text;
begin
  insert into public.waivers (version, kind, title, organizer, body)
  values ('fix-a-child', 'junior', 'Probe', 'FXE', 'Probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'fix-a-child')
  on conflict (key) do update set value = excluded.value;

  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);
  select id into kid  from public.add_my_child('Fix', 'Me', current_date - 60);
  select id into twin from public.add_my_child('Twin', 'Me', date '2018-04-04');
  select id into gone from public.add_my_child('Gone', 'Me', date '2018-05-05');
  perform public.remove_my_child(gone);
  perform public.accept_child_waiver(kid, 'fix-a-child', 'Maria Lopez');

  begin
    perform public.update_my_child(kid, 'Fix', 'Me', date '2018-10-23'); err := 'updated';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r1a_the_parent_is_locked', 'child_locked', err);

  begin
    perform public.admin_update_child(kid, 'Fix', 'Me', date '2018-10-23'); err := 'updated';
  exception when others then err := sqlerrm; end;
  select date_of_birth::text into v from public.players where id = kid;
  insert into _probe_result values
    ('r2a_a_parent_cannot_use_hers', 'not_authorized', err),
    ('r2b_and_the_child_is_unchanged', (current_date - 60)::text, v);

  perform set_config('request.jwt.claims', json_build_object('sub', CASEY)::text, true);
  begin
    perform public.admin_update_child(kid, 'Fix', 'Me', date '2018-10-23'); err := 'updated';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r2d_nor_can_a_pro', 'not_authorized', err);
  perform set_config('request.jwt.claims', json_build_object('sub', MARIA)::text, true);

  -- Rule 3, the parent.
  begin perform public.add_my_child('Old', 'Me', date '0017-03-04'); err := 'added';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r3a_year_17_is_refused_when_adding', 'invalid_birthday', err);
  begin perform public.update_my_child(twin, 'Twin', 'Me', date '0017-03-04'); err := 'updated';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r3b_and_when_the_parent_edits', 'invalid_birthday', err);
  begin perform public.add_my_child('Old', 'Me', (current_date - interval '100 years')::date - 1); err := 'added';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r3c_a_day_past_100_years_is_refused', 'invalid_birthday', err);
  begin perform public.add_my_child('Edge', 'Me', (current_date - interval '100 years')::date); err := 'added';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r3d_100_years_to_the_day_is_allowed', 'added', err);

  -- Tara.
  perform set_config('request.jwt.claims', json_build_object('sub', TARA)::text, true);
  begin
    select first_name || ' ' || last_name || ' ' || date_of_birth into v
      from public.admin_update_child(kid, '  Fixed ', 'Me', date '2018-10-23');
  exception when others then v := sqlerrm; end;
  insert into _probe_result values ('r1b_tara_fixes_it', 'Fixed Me 2018-10-23', v);
  select first_name || ' ' || last_name || ' ' || date_of_birth into v from public.players where id = kid;
  insert into _probe_result values ('r1c_and_it_is_saved', 'Fixed Me 2018-10-23', v);
  select child_first_name || ' ' || child_last_name || ' ' || child_date_of_birth into v
    from public.junior_waiver_acceptances where player_id = kid;
  insert into _probe_result values ('r1d_the_signature_says_what_was_signed', 'Fix Me ' || (current_date - 60), v);

  begin perform public.admin_update_child(kid, 'Fixed', 'Me', date '0018-10-23'); err := 'updated';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r3e_year_18_is_refused_for_tara_too', 'invalid_birthday', err);
  begin perform public.admin_update_child(kid, 'Fixed', 'Me', current_date + 1); err := 'updated';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r3f_and_tomorrow', 'invalid_birthday', err);

  -- The parent is locked by a decided program too, waiver or not; she is not.
  perform public.admin_preapprove_program(twin, (select id from public.junior_programs where name = 'Elite'));
  begin
    select first_name || ' ' || date_of_birth into v
      from public.admin_update_child(twin, 'Twin', 'Me', date '2018-04-05');
  exception when others then v := sqlerrm; end;
  insert into _probe_result values ('r1e_and_after_she_decided_a_program', 'Twin 2018-04-05', v);
  perform public.admin_update_child(twin, 'Twin', 'Me', date '2018-04-04');

  select p::text into before from public.players p where id = MARIA_P;
  begin perform public.admin_update_child(MARIA_P, 'Not', 'Child', date '2010-01-01'); err := 'updated';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r4a_never_an_adult', 'child_not_found', err);
  select p::text into v from public.players p where id = MARIA_P;
  insert into _probe_result values ('r4a2_and_the_adult_is_unchanged', before, v);
  begin perform public.admin_update_child(gone, 'Not', 'Here', date '2010-01-01'); err := 'updated';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r4b_never_a_removed_child', 'child_not_found', err);
  begin perform public.admin_update_child(kid, '   ', 'Me', date '2018-10-23'); err := 'updated';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r4c_never_a_blank_name', 'name_required', err);
  begin perform public.admin_update_child(kid, 'twin', 'me', date '2018-04-04'); err := 'updated';
  exception when others then err := sqlerrm; end;
  insert into _probe_result values ('r4d_never_two_of_one_child', 'child_exists', err);
  select first_name || ' ' || date_of_birth into v from public.players where id = kid;
  insert into _probe_result values ('r4e_and_none_of_those_changed_the_child', 'Fixed 2018-10-23', v);

  insert into _probe_result values ('r2c_a_signed_out_caller_cannot_call_it', 'false',
    coalesce(has_function_privilege('anon', to_regprocedure('public.admin_update_child(uuid,text,text,date)'), 'execute')::text, 'no such function'));
end $$;

select check_name, expected, actual,
       case when expected = actual then 'PASS' else 'FAIL' end as result
  from _probe_result order by check_name;
rollback;
