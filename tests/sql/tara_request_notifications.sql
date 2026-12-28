-- tara_request_notifications.sql
--
-- Issue #203, ask 1 (Alex agreed 2026-12-11; Tara has been told it is
-- coming): Tara hears about a parent's request the moment it is made, as
-- she hears about a late request. Written from the ask, not the code.
--
--   p1  A parent's program approval request tells every admin once each, and
--       no one else: type 'program_request', about the child (entity
--       'player'), in the words "<Parent first> <Parent last> asked to
--       approve <Child first> for <Program>.". A parent's note is never in
--       the words.
--   p2  Only a new request tells her: not a second tap, not a note added to
--       a request still waiting, not a request after she declined or
--       approved, not her own preapproval, not a request refused.
--   d1  A parent's drop-in request that creates at least one new date tells
--       every admin once each for the whole call, not once per date: type
--       'dropin_request', about the child, in the words "<Parent first>
--       <Parent last> asked to drop <Child first> into <Program> on
--       <Dates>.", the new dates only, as "Mon Jan 11", two joined by
--       "and", three as "A, B and C".
--   d2  A call that creates no new date tells nobody: a repeat, or a refusal.
--   d3  Fixed dates (2038, so never past): a day of the month below 10 has
--       no leading zero, "Mon Jan 4".
--   c1  A parent's requests tell her at most 10 times in 24 hours, program
--       and drop-in requests together (review of PR #206: a parent could
--       add, ask, remove and repeat, or ask, cancel and ask again, without
--       end). Past the cap the request still saves; only the notice is
--       skipped. Another parent's cap is their own.
--   n1  No account that is not an admin is told either.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;
create function pg_temp.try(q text) returns text language plpgsql as $f$
begin
  execute q;
  return 'ok';
exception when others then
  return sqlerrm;
end;
$f$;
-- Each admin's count of one type about one child, as "id:n" sorted by id.
create function pg_temp.told(p_type text, p_child uuid) returns text language sql as $f$
  select coalesce(string_agg(a.id || ':' || (select count(*) from public.notifications nt
                                               where nt.account_id = a.id and nt.type = p_type
                                                 and nt.entity_id = p_child), ',' order by a.id), '')
    from public.accounts a where a.role = 'admin';
$f$;
-- Each admin's count of both request types about any child of one parent,
-- removed children included.
create function pg_temp.told_parent(p_parent uuid) returns text language sql as $f$
  select coalesce(string_agg(a.id || ':' || (select count(*) from public.notifications nt
                                               join public.players p on p.id = nt.entity_id
                                              where nt.account_id = a.id and p.account_id = p_parent
                                                and nt.type in ('program_request', 'dropin_request')), ',' order by a.id), '')
    from public.accounts a where a.role = 'admin';
$f$;

-- A second admin, so "every admin once each" is more than one row. The
-- role guard lets only an admin move member and pro; this transaction rolls back.
alter table public.accounts disable trigger guard_account_privilege_columns;
update public.accounts set role = 'admin' where id = '66666666-6666-6666-6666-666666666666';
alter table public.accounts enable trigger guard_account_privilege_columns;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  DANA  constant uuid := '66666666-6666-6666-6666-666666666666';
  elite uuid; dot uuid; s uuid;
  quinn uuid; nora uuid; owen uuid; ivy uuid; cal uuid; bo uuid;
  PRIYA constant uuid := '55555555-5555-5555-5555-555555555555';
  LENA  constant uuid := '88888888-8888-8888-8888-888888888888';
  s38 uuid; kid uuid; pk uuid; dp uuid; i int;
  first date; dob date; both_told text; v text; n int; was int;
begin
  dob := (public.new_york_date(now()) - interval '9 years')::date;
  first := public.new_york_date(now()) + 7;
  -- Both admins, once each, in id order (Tara's id sorts first).
  both_told := TARA || ':1,' || DANA || ':1';

  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Req Probe Elite', '', true, 93) returning id into elite;
  -- Needs approval, so every drop-in date waits for Tara and tells her
  -- (decision 0070: a program that does not ask approves a date with space
  -- at once and tells nobody; junior_dropins_follow_approval.sql).
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order)
  values ('Req Probe Dot', '', true, 94) returning id into dot;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (MARIA, 'junior', 'Quinn', 'Probe', dob) returning id into quinn;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (MARIA, 'junior', 'Nora', 'Probe', dob) returning id into nora;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (MARIA, 'junior', 'Owen', 'Probe', dob) returning id into owen;
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (MARIA, 'junior', 'Ivy', 'Probe', dob) returning id into ivy;

  -- ---------------------------------------------------------------- p1
  perform pg_temp.as_user(MARIA);
  select r.status into v from public.request_program_approval(quinn, elite) r;
  insert into _probe_result values ('p1a_request_still_answers_requested', 'requested', coalesce(v, 'null'));
  insert into _probe_result values ('p1b_every_admin_told_once', both_told, pg_temp.told('program_request', quinn));
  perform pg_temp.as_user(null);
  select string_agg(distinct nt.entity_type || ' ' || nt.entity_id, ',') into v
    from public.notifications nt where nt.type = 'program_request' and nt.entity_id = quinn;
  insert into _probe_result values ('p1c_about_the_child', 'player ' || quinn, coalesce(v, 'no row'));
  select string_agg(distinct nt.body, ' | ') into v
    from public.notifications nt where nt.type = 'program_request' and nt.entity_id = quinn;
  insert into _probe_result values ('p1d_her_words',
    'Maria Alvarez asked to approve Quinn for Req Probe Elite.', coalesce(v, 'no row'));
  -- A first request with a note: told, and the note stays out of the words.
  perform pg_temp.as_user(MARIA);
  perform public.request_program_approval(nora, elite, 'Plays up with her brother');
  perform pg_temp.as_user(null);
  select string_agg(distinct nt.body, ' | ') into v
    from public.notifications nt where nt.type = 'program_request' and nt.entity_id = nora;
  insert into _probe_result values ('p1e_a_note_is_never_in_the_words',
    'Maria Alvarez asked to approve Nora for Req Probe Elite.', coalesce(v, 'no row'));
  insert into _probe_result values ('p1f_with_a_note_still_told_once', both_told, pg_temp.told('program_request', nora));

  -- ---------------------------------------------------------------- p2
  perform pg_temp.as_user(MARIA);
  perform public.request_program_approval(quinn, elite);
  insert into _probe_result values ('p2a_second_tap_tells_nobody', both_told, pg_temp.told('program_request', quinn));
  perform public.request_program_approval(quinn, elite, 'Added later');
  perform pg_temp.as_user(null);
  select coalesce(request_note, 'null') into v from public.program_approvals
   where player_id = quinn and program_id = elite;
  insert into _probe_result values ('p2b_the_note_is_still_added', 'Added later', v);
  insert into _probe_result values ('p2c_a_note_on_a_waiting_request_tells_nobody', both_told,
    pg_temp.told('program_request', quinn));

  -- Declined, then asked again: refused, and nobody told a second time.
  perform pg_temp.as_user(MARIA);
  perform public.request_program_approval(owen, elite);
  perform pg_temp.as_user(TARA);
  perform public.admin_decide_program_approval(owen, elite, false);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('p2d_after_a_decline_refused', 'approval_declined',
    pg_temp.try(format('select public.request_program_approval(%L, %L)', owen, elite)));
  insert into _probe_result values ('p2e_after_a_decline_tells_nobody', both_told, pg_temp.told('program_request', owen));

  -- Tara's own preapproval: nobody told. A parent asking afterwards: nobody.
  perform pg_temp.as_user(TARA);
  perform public.admin_preapprove_program(ivy, elite);
  insert into _probe_result values ('p2f_preapprove_tells_nobody', TARA || ':0,' || DANA || ':0',
    pg_temp.told('program_request', ivy));
  perform pg_temp.as_user(MARIA);
  select r.status into v from public.request_program_approval(ivy, elite) r;
  insert into _probe_result values ('p2g_after_approval_answers_approved', 'approved', coalesce(v, 'null'));
  insert into _probe_result values ('p2h_after_approval_tells_nobody', TARA || ':0,' || DANA || ':0',
    pg_temp.told('program_request', ivy));

  -- Refused: another parent's child.
  perform pg_temp.as_user(KEN);
  insert into _probe_result values ('p2i_another_parents_child_refused', 'not_your_child',
    pg_temp.try(format('select public.request_program_approval(%L, %L)', ivy, elite)));
  insert into _probe_result values ('p2j_a_refusal_tells_nobody', TARA || ':0,' || DANA || ':0',
    pg_temp.told('program_request', ivy));

  -- ---------------------------------------------------------------- d1
  perform pg_temp.as_user(null);
  insert into public.waivers (version, kind, title, organizer, body)
  values ('p-req-push', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p-req-push')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id = ROB;
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (dot, 'Req Probe', first, first + 28, '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now() - interval '2 days')
  returning id into s;
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cal', 'Probe', dob);
  select id into bo from public.add_my_child('Bo', 'Probe', dob);
  perform public.accept_child_waiver(cal, 'p-req-push', 'Rob Delgado');
  perform public.accept_child_waiver(bo, 'p-req-push', 'Rob Delgado');

  select string_agg(r.status, ',' order by r.class_date) into v
    from public.junior_request_dropins(s, cal, array[first, first + 7]) r;
  insert into _probe_result values ('d1a_request_still_answers_requested', 'requested,requested', coalesce(v, 'null'));
  insert into _probe_result values ('d1b_two_dates_every_admin_told_once', both_told, pg_temp.told('dropin_request', cal));
  perform pg_temp.as_user(null);
  select string_agg(distinct nt.entity_type || ' ' || nt.entity_id, ',') into v
    from public.notifications nt where nt.type = 'dropin_request' and nt.entity_id = cal;
  insert into _probe_result values ('d1c_about_the_child', 'player ' || cal, coalesce(v, 'no row'));
  select string_agg(distinct nt.body, ' | ') into v
    from public.notifications nt where nt.type = 'dropin_request' and nt.entity_id = cal;
  insert into _probe_result values ('d1d_her_words_two_dates',
    'Rob Delgado asked to drop Cal into Req Probe Dot on '
      || to_char(first, 'Dy Mon FMDD') || ' and ' || to_char(first + 7, 'Dy Mon FMDD') || '.',
    coalesce(v, 'no row'));

  -- Three dates, given out of order: "A, B and C", in date order.
  perform pg_temp.as_user(ROB);
  perform public.junior_request_dropins(s, bo, array[first + 14, first, first + 7]);
  perform pg_temp.as_user(null);
  select string_agg(distinct nt.body, ' | ') into v
    from public.notifications nt where nt.type = 'dropin_request' and nt.entity_id = bo;
  insert into _probe_result values ('d1e_her_words_three_dates',
    'Rob Delgado asked to drop Bo into Req Probe Dot on '
      || to_char(first, 'Dy Mon FMDD') || ', ' || to_char(first + 7, 'Dy Mon FMDD')
      || ' and ' || to_char(first + 14, 'Dy Mon FMDD') || '.',
    coalesce(v, 'no row'));
  insert into _probe_result values ('d1f_three_dates_still_once_each', both_told, pg_temp.told('dropin_request', bo));

  -- ---------------------------------------------------------------- d2
  perform pg_temp.as_user(ROB);
  perform public.junior_request_dropins(s, cal, array[first, first + 7]);
  insert into _probe_result values ('d2a_repeat_tells_nobody', both_told, pg_temp.told('dropin_request', cal));
  insert into _probe_result values ('d2b_a_refusal_tells_nobody', 'not_a_class_date',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s, cal, array[first + 21, first + 1])));
  insert into _probe_result values ('d2c_after_the_refusal_still_once', both_told, pg_temp.told('dropin_request', cal));
  -- One date already asked, one new: told once more, naming the new date only.
  perform public.junior_request_dropins(s, cal, array[first + 7, first + 14]);
  perform pg_temp.as_user(null);
  select count(*) into n from public.notifications nt
   where nt.type = 'dropin_request' and nt.entity_id = cal;
  insert into _probe_result values ('d2d_a_new_date_beside_an_old_one_told_again', '4', n::text);
  select count(*) into n from public.notifications nt
   where nt.type = 'dropin_request' and nt.entity_id = cal
     and nt.body = 'Rob Delgado asked to drop Cal into Req Probe Dot on ' || to_char(first + 14, 'Dy Mon FMDD') || '.';
  insert into _probe_result values ('d2e_naming_the_new_date_only', '2', n::text);

  -- ---------------------------------------------------------------- d3
  -- Expected words written out by hand: 2038-01-04 is a Monday.
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity,
      member_price_cents, nonmember_price_cents, dropin_member_price_cents, dropin_nonmember_price_cents,
      member_opens_at, public_opens_at, status, published_at)
  values (dot, 'Req Probe 2038', date '2038-01-04', date '2038-02-01', '16:00', '17:00', 8, 16000, 18000, 2000, 2500,
          now() - interval '2 days', now() - interval '1 day', 'published', now() - interval '2 days')
  returning id into s38;
  -- Counted from here: in the week before a Monday Jan 4 the dates
  -- asked for above read the same (2026-12-28 turned main red).
  select count(*) into was from public.notifications nt
   where nt.type = 'dropin_request' and nt.entity_id = cal
     and nt.body = 'Rob Delgado asked to drop Cal into Req Probe Dot on Mon Jan 4 and Mon Jan 11.';
  perform pg_temp.as_user(ROB);
  perform public.junior_request_dropins(s38, cal, array[date '2038-01-11', date '2038-01-04']);
  perform pg_temp.as_user(null);
  select count(*) into n from public.notifications nt
   where nt.type = 'dropin_request' and nt.entity_id = cal
     and nt.body = 'Rob Delgado asked to drop Cal into Req Probe Dot on Mon Jan 4 and Mon Jan 11.';
  insert into _probe_result values ('d3a_fixed_dates_no_leading_zero', '2', (n - was)::text);

  -- ---------------------------------------------------------------- c1
  -- Ken: add a child, ask, remove it, twelve times.
  for i in 1..12 loop
    perform pg_temp.as_user(KEN);
    select id into kid from public.add_my_child('Spam' || i, 'Probe', dob);
    perform public.request_program_approval(kid, elite);
    perform public.remove_my_child(kid);
    if i = 10 then
      insert into _probe_result values ('c1a_add_ask_remove_told_ten_times', TARA || ':10,' || DANA || ':10',
        pg_temp.told_parent(KEN));
    end if;
  end loop;
  insert into _probe_result values ('c1b_then_no_more', TARA || ':10,' || DANA || ':10', pg_temp.told_parent(KEN));
  perform pg_temp.as_user(null);
  select count(*) into n from public.program_approvals a join public.players p on p.id = a.player_id
   where p.account_id = KEN and a.program_id = elite and a.status = 'requested';
  insert into _probe_result values ('c1c_every_request_still_saved', '12', n::text);

  -- Priya: seven program requests, then ask, cancel and ask again for one
  -- drop-in date. The drop-ins count toward the same ten.
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id = PRIYA;
  perform pg_temp.as_user(PRIYA);
  for i in 1..7 loop
    select id into kid from public.add_my_child('Loop' || i, 'Probe', dob);
    perform public.request_program_approval(kid, elite);
    perform public.remove_my_child(kid);
  end loop;
  select id into pk from public.add_my_child('Pia', 'Probe', dob);
  perform public.accept_child_waiver(pk, 'p-req-push', 'Priya Raman');
  for i in 1..4 loop
    select r.dropin_id into dp from public.junior_request_dropins(s, pk, array[first + 21]) r;
    if i < 4 then
      perform public.junior_cancel_dropin(dp);
    end if;
  end loop;
  insert into _probe_result values ('c1d_drop_ins_count_toward_the_same_ten', TARA || ':10,' || DANA || ':10',
    pg_temp.told_parent(PRIYA));
  perform pg_temp.as_user(null);
  select string_agg(d.status, ',') into v from public.junior_dropins d
   where d.player_id = pk and d.status <> 'canceled';
  insert into _probe_result values ('c1e_the_drop_in_past_the_cap_still_saved', 'requested', coalesce(v, 'none'));
  perform pg_temp.as_user(PRIYA);
  select id into kid from public.add_my_child('After', 'Probe', dob);
  perform public.request_program_approval(kid, elite);
  insert into _probe_result values ('c1f_a_program_request_after_drop_ins_silent', TARA || ':10,' || DANA || ':10',
    pg_temp.told_parent(PRIYA));

  -- The window is 24 hours: Ken's ten, 23 hours old, still count; 25 hours
  -- old, they do not.
  perform pg_temp.as_user(null);
  update public.notifications nt set created_at = now() - interval '23 hours'
    from public.players p
   where p.id = nt.entity_id and p.account_id = KEN and nt.type in ('program_request', 'dropin_request');
  perform pg_temp.as_user(KEN);
  select id into kid from public.add_my_child('Late1', 'Probe', dob);
  perform public.request_program_approval(kid, elite);
  insert into _probe_result values ('c1h_23_hours_old_still_counts', TARA || ':10,' || DANA || ':10',
    pg_temp.told_parent(KEN));
  perform pg_temp.as_user(null);
  update public.notifications nt set created_at = now() - interval '25 hours'
    from public.players p
   where p.id = nt.entity_id and p.account_id = KEN and nt.type in ('program_request', 'dropin_request');
  perform pg_temp.as_user(KEN);
  select id into kid from public.add_my_child('Late2', 'Probe', dob);
  perform public.request_program_approval(kid, elite);
  insert into _probe_result values ('c1i_25_hours_old_no_longer_counts', TARA || ':11,' || DANA || ':11',
    pg_temp.told_parent(KEN));

  -- Lena: her own cap, untouched by Ken's and Priya's.
  perform pg_temp.as_user(null);
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values
    (LENA, 'junior', 'Lia', 'Probe', dob) returning id into kid;
  perform pg_temp.as_user(LENA);
  perform public.request_program_approval(kid, elite);
  insert into _probe_result values ('c1g_another_parents_cap_is_their_own', both_told, pg_temp.told_parent(LENA));

  -- ---------------------------------------------------------------- n1
  select count(*) into n from public.notifications nt
    join public.accounts a on a.id = nt.account_id
   where nt.type in ('program_request', 'dropin_request') and a.role <> 'admin';
  insert into _probe_result values ('n1a_no_one_else_told', '0', n::text);
end;
$$;

select check_name, expected, actual,
       case when actual is not distinct from expected then 'PASS' else 'FAIL' end as result
  from _probe_result order by check_name;

rollback;
