-- signup_then_tara_decides.sql
--
-- Decision 0073, written from Tara's words of 2026-12-27 and the rules Alex
-- set from them, not from the functions: "let them sign up and then allow me
-- to say yes, they can come in or no, they cannot."
--
--   a  In a program that needs approval anyone may ask: a child she approved
--      before is in at once, any other waits ('requested'). A program that
--      needs none is unchanged. Every other refusal still refuses.
--   b  A waiting sign-up holds no place and counts nowhere: not the cap, her
--      counts, the roster, the pro's list, the group message, the board
--      report, and it cannot be charged.
--   c  Her yes: in, the parent told, the child's drop-ins there covered; past
--      the cap too. Her no: declined, the parent told, no asking again for
--      that session. Each answer once, and only hers.
--   d  The parent takes a waiting one back, never one she answered.
--   e  The words, exactly, and who hears them; ten notices a day, no more.
--   f  What a parent's page and the released apps read.
--   g  A canceled session, a deleted account, a membership change, a child
--      moved to another family, a removed child.
--   i  A request that was never in is not a canceled sign-up on her roster.
--   j  Her Add after her no replaces the no.   k  Approving the program leaves
--      a waiting one waiting.   l  Approving it after a no opens Register
--      again: her newest word wins.   m  Nothing is answered once the last
--      class has ended.
--
-- Fixtures: Maria (member) and Rob (non-member) with children 10 years old,
-- on "Gate Elite" (needs approval, any age) and "Gate Dot" (needs none).

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.try(q text) returns text language plpgsql as $f$
begin
  execute q; return 'ok';
exception when others then return sqlerrm;
end $f$;
create function pg_temp.val(q text) returns text language plpgsql as $f$
declare v text;
begin
  execute q into v; return v;
exception when others then return sqlerrm;
end $f$;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;
create function pg_temp.ask(s uuid, k uuid) returns text language sql as $f$
  select pg_temp.val(format('select x.status || ''/'' || x.price_cents from public.junior_sign_up(%L, %L) x', s, k));
$f$;
create function pg_temp.state(s uuid, k uuid) returns text language sql as $f$
  select coalesce(string_agg(status, ',' order by signed_up_at, status), 'NONE')
    from public.junior_session_signups where session_id = s and player_id = k;
$f$;
-- The sign-up of a child in a session that is not canceled.
create function pg_temp.sid(s uuid, k uuid) returns uuid language sql as $f$
  select id from public.junior_session_signups where session_id = s and player_id = k and status <> 'canceled';
$f$;
-- "Jan 4" for a date, by hand (as junior_notices.sql).
create function pg_temp.mon_d(d date) returns text language sql as $f$
  select (array['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'])[extract(month from d)::int]
         || ' ' || extract(day from d)::int;
$f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  elite uuid; dot uuid; teen uuid;
  ava uuid; eli uuid; bea uuid; may uuid; cal uuid; zed uuid; dee uuid;
  mon date; dob date;
  s1 uuid; s2 uuid; s3 uuid; s4 uuid; s5 uuid; s_dot uuid; s_teen uuid; s_over uuid; s_later uuid;
  s_today uuid; s_wk uuid; s_x uuid; s_del uuid;
  sg uuid; sg2 uuid; d1 uuid; n int; v text;
begin
  mon := current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7;   -- a Monday 7 to 13 days out
  dob := (current_date - interval '10 years 1 month')::date;
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order) values
    ('Gate Elite', '', true, 90), ('Gate Dot', '', false, 91), ('Gate Teen', 'Ages 13-17', true, 92);
  select id into elite from public.junior_programs where name = 'Gate Elite';
  select id into dot   from public.junior_programs where name = 'Gate Dot';
  select id into teen  from public.junior_programs where name = 'Gate Teen';

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p-0073', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p-0073')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242', card_declined_at = null
   where id in (MARIA, ROB);

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Gate', dob);
  select id into eli from public.add_my_child('Eli', 'Gate', dob);
  select id into may from public.add_my_child('May', 'Gate', dob);
  select id into bea from public.add_my_child('Bea', 'Gate', dob);     -- never signed
  perform public.accept_child_waiver(k, 'p-0073', 'Maria Probe') from unnest(array[ava, eli, may]) k;
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cal', 'Gate', dob);
  select id into zed from public.add_my_child('Zed', 'Gate', dob);
  perform public.accept_child_waiver(k, 'p-0073', 'Rob Probe') from unnest(array[cal, zed]) k;
  perform pg_temp.as_user(KEN);
  select id into dee from public.add_my_child('Dee', 'Gate', dob);
  perform public.accept_child_waiver(dee, 'p-0073', 'Ken Probe');      -- no card

  perform pg_temp.as_user(TARA);
  -- One place only, open to everyone.
  select id into s1 from public.admin_save_junior_session(null, elite, 'One place', mon, mon + 21, '16:00', '17:00',
      1, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s2 from public.admin_save_junior_session(null, elite, 'Two', mon, mon + 21, '17:00', '18:00',
      8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s3 from public.admin_save_junior_session(null, elite, 'Three', mon, mon + 21, '18:00', '19:00',
      8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s4 from public.admin_save_junior_session(null, elite, 'Four', mon, mon + 21, '19:00', '20:00',
      8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s5 from public.admin_save_junior_session(null, elite, 'Five', mon, mon + 21, '20:00', '21:00',
      8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_dot from public.admin_save_junior_session(null, dot, 'Dot', mon, mon + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_teen from public.admin_save_junior_session(null, teen, 'Teen', mon, mon + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_later from public.admin_save_junior_session(null, elite, 'Later', mon, mon + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() + interval '2 days', now() + interval '3 days', true);
  -- Its last class was yesterday.
  select id into s_over from public.admin_save_junior_session(null, elite, 'Over', current_date - 8, current_date - 1, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '20 days', now() - interval '19 days', true);
  -- Runs today, and started a week ago: the pro's list and the board report.
  select id into s_today from public.admin_save_junior_session(null, elite, 'Today', current_date - 7, current_date + 7, '23:57', '23:59',
      8, 30000, 34000, 4000, 4500, now() - interval '20 days', now() - interval '19 days', true);
  -- Drop-ins open week by week, first class more than two weeks out.
  select id into s_wk from public.admin_save_junior_session(null, elite, 'By week', mon + 14, mon + 35, '16:00', '17:00',
      8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true, true);
  select id into s_x from public.admin_save_junior_session(null, elite, 'Canceled', mon, mon + 21, '10:00', '11:00',
      8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_del from public.admin_save_junior_session(null, elite, 'Deleted', mon, mon + 21, '11:00', '12:00',
      8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(s)
    from unnest(array[s1, s2, s3, s4, s5, s_dot, s_teen, s_later, s_over, s_today, s_wk, s_x, s_del]) s;
  -- She approved Zed for Gate Elite before today.
  perform public.admin_preapprove_program(zed, elite);

  -- ============================================================ a who asks
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('a1_not_approved_waits_at_the_member_price', 'requested/30000', pg_temp.ask(s1, ava));
  insert into _probe_result values ('a2_no_approval_needed_is_in', 'in/16000', pg_temp.ask(s_dot, ava));
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('a3_approved_before_is_in_at_once', 'in/34000', pg_temp.ask(s1, zed));

  -- b1: s1 has one place. Ava waiting did not take it: Zed just did.
  insert into _probe_result values ('b1_waiting_holds_no_place', 'requested|in',
    pg_temp.state(s1, ava) || '|' || pg_temp.state(s1, zed));
  insert into _probe_result values ('a4_full_still_refuses', 'session_full', pg_temp.ask(s1, cal));
  insert into _probe_result values ('a5_ages_still_refuse', 'age_out_of_range', pg_temp.ask(s_teen, cal));
  insert into _probe_result values ('a6_not_open_still_refuses', 'registration_not_open', pg_temp.ask(s_later, cal));
  insert into _probe_result values ('a7_over_still_refuses', 'session_over', pg_temp.ask(s_over, cal));
  insert into _probe_result values ('a8_not_their_child', 'not_your_child', pg_temp.ask(s2, ava));
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('a9_waiver_still_refuses', 'junior_waiver_required', pg_temp.ask(s2, bea));
  perform pg_temp.as_user(KEN);
  update public.app_settings set value = 'true' where key in ('card_required', 'payments_enabled');
  insert into _probe_result values ('a10_card_still_refuses', 'card_required', pg_temp.ask(s2, dee));
  update public.app_settings set value = 'false' where key = 'payments_enabled';
  select count(*) into n from public.junior_session_signups
   where player_id in (cal, bea, dee) or session_id in (s_teen, s_later, s_over);
  insert into _probe_result values ('a11_and_no_row_from_any_refusal', '0', n::text);

  -- ============================================================ e the words
  select coalesce(string_agg(type || '|' || entity_type || '|' || (entity_id = ava) || '|' || body, ' ; '), 'NONE') into v
    from public.notifications where account_id = MARIA and entity_id = ava and type like 'signup%';
  insert into _probe_result values ('e1_the_parent_reads_taras_line',
    'signup_waiting|player|true|Tara will confirm your spot in the clinic momentarily.', v);
  select coalesce(string_agg(type || '|' || entity_type || '|' || (entity_id = ava) || '|' || body, ' ; '), 'NONE') into v
    from public.notifications where account_id = TARA and type = 'signup_request';
  insert into _probe_result values ('e2_tara_hears_once',
    'signup_request|player|true|' || (select first_name || ' ' || last_name from public.accounts where id = MARIA)
      || ' asked to sign up Ava for Gate Elite.', v);
  select count(*) into n from public.notifications
   where account_id = MARIA and entity_id = ava and type = 'session_signed_up' and body like '%Gate Elite%';
  insert into _probe_result values ('e3_not_told_in_while_waiting', '0', n::text);

  -- a second tap, as app 1.1.2 allows
  perform pg_temp.as_user(MARIA);
  select id into sg from public.junior_session_signups where session_id = s1 and player_id = ava;
  -- (s1 is full now: the answer is still "waiting", not "full")
  insert into _probe_result values ('a12_second_tap_is_the_same_answer', sg::text || '/requested',
    pg_temp.val(format('select x.signup_id || ''/'' || x.status from public.junior_sign_up(%L, %L) x', s1, ava)));
  select (select count(*) from public.junior_session_signups where session_id = s1 and player_id = ava) || '/'
      || (select count(*) from public.notifications where entity_id = ava and type = 'signup_waiting') || '/'
      || (select count(*) from public.notifications where entity_id = ava and type = 'signup_request' and account_id = TARA) into v;
  insert into _probe_result values ('a13_and_writes_and_sends_nothing', '1/1/1', v);

  -- ============================================================ f what parents read
  select x.needs_approval || '|' || x.approval_status || '|' || x.my_signup_status || '|' || (x.my_signup_id = sg) into v
    from public.junior_sessions_for_child(ava) x where x.session_id = s1;
  insert into _probe_result values ('f1_waiting_card', 'true|approved|requested|true', v);
  select x.needs_approval || '|' || x.approval_status || '|' || coalesce(x.my_signup_status, 'null') into v
    from public.junior_sessions_for_child(may) x where x.session_id = s2;
  insert into _probe_result values ('f2_not_asked_yet_may_register', 'true|approved|null', v);
  select x.needs_approval || '|' || coalesce(x.approval_status, 'null') || '|' || x.my_signup_status into v
    from public.junior_sessions_for_child(ava) x where x.session_id = s_dot;
  insert into _probe_result values ('f3_a_plain_program_is_unchanged', 'false|null|in', v);
  select string_agg(b.status, ',') into v from public.my_junior_bookings() b where b.kind = 'session' and b.session_id = s1;
  insert into _probe_result values ('f4_waiting_is_in_the_bookings', 'requested', v);
  -- Request Approval is offered where needs_approval is true and nothing was
  -- ever asked: nowhere now. Zed's Approved still shows.
  select x.needs_approval::text into v from public.junior_programs_for_child(may) x where x.id = elite;
  insert into _probe_result values ('f5_request_approval_is_not_offered', 'false', v);
  perform pg_temp.as_user(ROB);
  select x.needs_approval::text into v from public.junior_programs_for_child(zed) x where x.id = elite;
  insert into _probe_result values ('f6_an_approved_child_still_says_so', 'true', v);
  -- Week by week (0071): a waiting child is offered only the open dates (none
  -- yet, the first class is over two weeks out); a signed-up one all four.
  perform pg_temp.as_user(MARIA);
  perform pg_temp.ask(s_wk, may);
  select cardinality(x.class_dates)::text into v from public.junior_sessions_for_child(may) x where x.session_id = s_wk;
  insert into _probe_result values ('f7_waiting_sees_only_open_drop_in_dates', '0', v);

  -- ============================================================ b counts nowhere
  perform pg_temp.ask(s_today, ava);
  perform pg_temp.ask(s2, ava);
  insert into _probe_result values ('b2_two_wait', 'requested|requested', pg_temp.state(s_today, ava) || '|' || pg_temp.state(s2, ava));
  perform pg_temp.as_user(TARA);
  select x.signed_up::text into v from public.admin_junior_sessions() x where x.id = s2;
  insert into _probe_result values ('b3_not_signed_up_on_her_list', '0', v);
  select string_agg(distinct x.signed_up::text, ',') into v from public.admin_junior_session_days(s2) x;
  insert into _probe_result values ('b4_nor_on_any_class', '0', v);
  select count(*) into n from public.admin_junior_session_roster(s2) x;
  insert into _probe_result values ('b5_nor_on_the_roster', '0', n::text);
  select count(*) into n from public.junior_session_recipients(s2) x where x.account_id = MARIA;
  insert into _probe_result values ('b6_nor_in_message_the_group', '0', n::text);
  select fees_due_cents::text into v from public.admin_board_report(current_date - 7, current_date - 7);
  insert into _probe_result values ('b7_owes_nothing_on_the_report', '0', v);
  select coalesce(sum(fees_due_cents), 0)::text into v from public.admin_board_report_clinics(current_date - 7, current_date - 7) x where x.clinic_id = s_today;
  insert into _probe_result values ('b8_nor_on_its_row', '0', v);
  update public.app_settings set value = 'true' where key = 'payments_enabled';
  select id into sg2 from public.junior_session_signups where session_id = s2 and player_id = ava;
  insert into _probe_result values ('b9_cannot_be_charged', 'not_owed',
    pg_temp.try(format('select public.admin_charge_junior_signup(%L)', sg2)));
  update public.app_settings set value = 'false' where key = 'payments_enabled';
  select count(*) into n from public.payments where junior_signup_id = sg2;
  insert into _probe_result values ('b10_no_fee_made', '0', n::text);
  perform pg_temp.as_user(CASEY);
  select count(*) into n from public.pro_junior_week() w where w.session_id = s_today and w.child_id = ava;
  insert into _probe_result values ('b11_not_on_the_pros_list', '0', n::text);
  -- The day's drop-in space is the cap less those in: a waiting child is not.
  -- (Orange-like program, cap 1, one row waiting: put there by hand, since a
  -- program that needs no approval makes none.)
  perform pg_temp.as_user(null);
  update public.junior_sessions set capacity = 1 where id = s_dot;
  update public.junior_session_signups set status = 'requested' where session_id = s_dot and player_id = ava;
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('b12_leaves_the_drop_in_space', 'approved',
    pg_temp.val(format('select x.status from public.junior_request_dropins(%L, %L, array[%L::date]) x', s_dot, cal, mon)));

  -- A waiting child may still ask for single dates; each is Tara's call (0070).
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('b13_a_waiting_child_may_ask_for_a_date', 'requested',
    pg_temp.val(format('select x.status from public.junior_request_dropins(%L, %L, array[%L::date]) x', s2, ava, mon)));
  select id into d1 from public.junior_dropins where session_id = s2 and player_id = ava;

  -- And a date already asked for stays asked while the sign-up waits.
  perform pg_temp.val(format('select x.status from public.junior_request_dropins(%L, %L, array[%L::date]) x', s2, eli, mon));
  perform pg_temp.ask(s2, eli);
  select string_agg(status, ',') into v from public.junior_dropins where session_id = s2 and player_id = eli;
  insert into _probe_result values ('b14_waiting_leaves_an_asked_date_alone', 'requested', v);
  delete from public.junior_session_signups where session_id = s2 and player_id = eli;

  -- ============================================================ c her answer
  -- Only hers: a parent, another parent and a pro cannot give it.
  perform pg_temp.try(format('select public.admin_decide_signup(%L, true)', sg2));
  perform pg_temp.as_user(ROB);
  perform pg_temp.try(format('select public.admin_decide_signup(%L, true)', sg2));
  perform pg_temp.as_user(CASEY);
  perform pg_temp.try(format('select public.admin_decide_signup(%L, true)', sg2));
  perform pg_temp.as_user(null);
  perform pg_temp.try(format('select public.admin_decide_signup(%L, true)', sg2));
  insert into _probe_result values ('c1_nobody_else_can_say_yes', 'requested', pg_temp.state(s2, ava));
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('c2_nor_read_the_list', 'not_authorized',
    pg_temp.try('select * from public.admin_junior_signup_requests()'));

  perform pg_temp.as_user(TARA);
  select string_agg(x.child_first_name || ' ' || x.child_last_name || '/' || x.age || '/' || x.program_name || '/' || x.weekday
                    || '/' || x.parent_first_name || '/' || (x.parent_phone is not distinct from (select phone from public.accounts where id = MARIA))
                    || '/' || x.status || '/' || x.signed_up || ' of ' || x.capacity, ',') into v
    from public.admin_junior_signup_requests(s1) x;
  insert into _probe_result values ('c3_her_list_says_who',
    'Ava Gate/10/Gate Elite/1/' || (select first_name from public.accounts where id = MARIA) || '/true/requested/1 of 1', v);
  insert into _probe_result values ('c4_an_answer_is_yes_or_no', 'decision_required',
    pg_temp.try(format('select public.admin_decide_signup(%L, null)', sg2)));
  insert into _probe_result values ('c5_yes', 'in',
    pg_temp.val(format('select x.status from public.admin_decide_signup(%L, true) x', sg2)));
  select status || '/' || (decided_by = TARA) || '/' || (decided_at is not null) || '/' || price_cents into v
    from public.junior_session_signups where id = sg2;
  insert into _probe_result values ('c6_and_it_is_so', 'in/true/true/30000', v);
  select string_agg(type || '|' || body, ' ; ') into v from public.notifications
   where account_id = MARIA and entity_id = ava and type = 'session_signed_up' and body like '%Gate Elite%';
  insert into _probe_result values ('e4_yes_tells_the_parent',
    'session_signed_up|Ava is in Gate Elite, Mondays at 5:00 PM, starting ' || pg_temp.mon_d(mon) || '.', v);
  select status into v from public.junior_dropins where id = d1;
  insert into _probe_result values ('c7_yes_covers_the_drop_in', 'canceled', v);
  select x.signed_up::text into v from public.admin_junior_sessions() x where x.id = s2;
  insert into _probe_result values ('c8_now_it_counts', '1', v);
  insert into _probe_result values ('c9_no_second_answer', 'signup_not_open',
    pg_temp.try(format('select public.admin_decide_signup(%L, false)', sg2)));
  insert into _probe_result values ('c10_and_the_yes_stands', 'in', pg_temp.state(s2, ava));
  -- s1 is full with Zed: capacity never blocks her.
  insert into _probe_result values ('c11_yes_past_the_cap', 'in',
    pg_temp.val(format('select x.status from public.admin_decide_signup(%L, true) x', sg)));
  insert into _probe_result values ('c12_unknown_sign_up', 'signup_not_found',
    pg_temp.try(format('select public.admin_decide_signup(%L, true)', gen_random_uuid())));

  -- No.
  perform pg_temp.as_user(MARIA);
  perform pg_temp.ask(s3, may);
  select id into sg from public.junior_session_signups where session_id = s3 and player_id = may;
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('c13_no', 'declined',
    pg_temp.val(format('select x.status from public.admin_decide_signup(%L, false) x', sg)));
  select string_agg(type || '|' || entity_type || '|' || body, ' ; ') into v from public.notifications
   where account_id = MARIA and entity_id = may and type not in ('signup_waiting');
  insert into _probe_result values ('e5_no_tells_the_parent',
    'signup_declined|player|May''s spot in Gate Elite wasn''t approved.', v);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('c14_no_asking_again', 'signup_declined', pg_temp.ask(s3, may));
  insert into _probe_result values ('c15_one_declined_row', 'declined', pg_temp.state(s3, may));
  select x.approval_status || '|' || x.my_signup_status into v
    from public.junior_sessions_for_child(may) x where x.session_id = s3;
  insert into _probe_result values ('f8_declined_card_offers_no_register', 'declined|declined', v);
  insert into _probe_result values ('c16_another_session_may_still_be_asked', 'requested/30000', pg_temp.ask(s4, may));
  -- Her own Add still works after her no, and on a waiting child is her yes.
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_add_to_session(%L, %L)', s3, may));
  insert into _probe_result values ('c17_her_add_replaces_her_no', 'canceled,in', pg_temp.state(s3, may));
  perform pg_temp.as_user(MARIA);
  select x.my_signup_status into v from public.junior_sessions_for_child(may) x where x.session_id = s3;
  insert into _probe_result values ('f9_in_wins_over_an_old_no', 'in', v);
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('c18_add_on_a_waiting_child', 'in',
    pg_temp.val(format('select x.status from public.admin_add_to_session(%L, %L) x', s4, may)));
  insert into _probe_result values ('c19_is_that_one_row', 'in', pg_temp.state(s4, may));

  -- ============================================================ d taking it back
  perform pg_temp.as_user(ROB);
  perform pg_temp.ask(s4, cal);
  select id into sg from public.junior_session_signups where session_id = s4 and player_id = cal;
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('d1_not_another_familys', 'not_your_child',
    pg_temp.try(format('select public.junior_cancel_signup(%L)', sg)));
  insert into _probe_result values ('d2_still_waiting', 'requested', pg_temp.state(s4, cal));
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('d3_taken_back', 'canceled',
    pg_temp.val(format('select x.status from public.junior_cancel_signup(%L) x', sg)));
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('d4_her_yes_comes_too_late', 'signup_not_open',
    pg_temp.try(format('select public.admin_decide_signup(%L, true)', sg)));
  insert into _probe_result values ('d5_stays_canceled', 'canceled', pg_temp.state(s4, cal));
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('d6_and_may_ask_again', 'requested/34000', pg_temp.ask(s4, cal));
  select id into sg from public.junior_session_signups where session_id = s1 and player_id = zed;
  insert into _probe_result values ('d7_not_one_already_in', 'signup_not_open',
    pg_temp.try(format('select public.junior_cancel_signup(%L)', sg)));
  insert into _probe_result values ('d8_still_in', 'in', pg_temp.state(s1, zed));

  -- ============================================================ e the cap on notices
  -- Rob's requests today: 2 (s4 twice). Eight more make ten; the next saves
  -- and tells nobody but him.
  insert into public.notifications (account_id, type, entity_type, entity_id, body)
  select TARA, 'dropin_request', 'player', cal, 'probe ' || i from generate_series(1, 8) i;
  insert into _probe_result values ('e6_the_eleventh_still_saves', 'requested/34000', pg_temp.ask(s5, cal));
  select count(*) into n from public.notifications where account_id = TARA and entity_id = cal and type = 'signup_request';
  insert into _probe_result values ('e7_and_tells_tara_nothing', '2', n::text);
  -- Sign-up requests count toward the same ten: with these two and eight
  -- drop-in ones a drop-in request is quiet as well.
  perform pg_temp.try(format('select public.junior_request_dropins(%L, %L, array[%L::date])', s3, cal, mon));
  select count(*) into n from public.notifications where account_id = TARA and entity_id = cal and type = 'dropin_request';
  insert into _probe_result values ('e8_one_cap_for_all_requests', '8', n::text);
  select count(*) into n from public.notifications
   where (type like 'signup%' or type = 'session_signed_up') and body ilike '%waitlist%';
  insert into _probe_result values ('e9_never_called_a_waitlist', '0', n::text);

  -- ============================================================ g what else happens to one
  -- The session is canceled: told, and closed.
  perform pg_temp.ask(s_x, cal);
  perform pg_temp.as_user(TARA);
  perform public.admin_cancel_junior_session(s_x);
  insert into _probe_result values ('g1_canceled_session_closes_it', 'canceled', pg_temp.state(s_x, cal));
  select string_agg(body, ' ; ') into v from public.notifications where account_id = ROB and type = 'clinic_canceled';
  insert into _probe_result values ('g2_and_tells_the_parent', 'Canceled has been canceled.', v);
  -- Tara makes Rob a member: his waiting price follows, one she typed stays.
  update public.junior_session_signups set price_set_by_admin = true, price_cents = 11100 where session_id = s5 and player_id = cal;
  perform public.admin_set_membership((select id from public.players where account_id = ROB and kind = 'adult'), true);
  select string_agg(s.price_cents::text, ',' order by s.price_cents) into v
    from public.junior_session_signups s where s.player_id = cal and s.status = 'requested';
  insert into _probe_result values ('g3_the_price_follows_the_family', '11100,30000', v);
  -- The child moves to Maria's family: the waiting one is hers to pay for.
  perform pg_temp.as_user(TARA);
  update public.players set account_id = MARIA where id = cal;
  select string_agg(distinct (s.account_id = MARIA)::text, ',') into v
    from public.junior_session_signups s where s.player_id = cal and s.status = 'requested';
  insert into _probe_result values ('g5_moves_with_the_child', 'true', v);
  -- An account deleted: its waiting ones close, one on a finished session too.
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cy', 'Gate', dob);
  perform public.accept_child_waiver(cal, 'p-0073', 'Rob Probe');
  perform pg_temp.ask(s_del, cal);
  -- A child whose only booking is waiting is not removed under Tara.
  insert into _probe_result values ('g4_not_removed_while_waiting', 'child_has_upcoming',
    pg_temp.try(format('select public.remove_my_child(%L)', cal)));
  perform pg_temp.as_user(null);
  insert into public.junior_session_signups (session_id, player_id, account_id, status, source, was_member, price_cents)
  values (s_over, cal, ROB, 'requested', 'parent', false, 18000);
  update public.accounts set deleted_at = now() where id = ROB;
  insert into _probe_result values ('g6_a_deleted_account_closes_them', 'canceled|canceled',
    pg_temp.state(s_del, cal) || '|' || pg_temp.state(s_over, cal));
end $$;

-- Second block, from the audit of 2026-12-27. Its times are set by hand:
-- now() stands still inside one transaction.
do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  elite uuid; k uuid[]; i int; mon date; dob date; ss uuid[]; s uuid; sg uuid; n int; v text;
begin
  mon := current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7;
  dob := (current_date - interval '10 years 1 month')::date;
  select id into elite from public.junior_programs where name = 'Gate Elite';
  update public.accounts set stripe_customer_id = 'cus_probe_ken2', card_last4 = '4242' where id = KEN;
  perform pg_temp.as_user(TARA);
  for i in 1..6 loop
    select x.id into s from public.admin_save_junior_session(null, elite, 'Audit ' || i, mon, mon + 21, ((i + 6) || ':00')::time, ((i + 7) || ':00')::time,
        8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true) x;
    perform public.admin_publish_junior_session(s);
    ss[i] := s;
  end loop;
  perform pg_temp.as_user(KEN);
  for i in 1..5 loop
    select x.id into sg from public.add_my_child('Kid' || i, 'Audit', dob) x;
    k[i] := sg;
    perform public.accept_child_waiver(k[i], 'p-0073', 'Ken Probe');
  end loop;

  -- ============================================================ i never in, so never canceled on her roster
  -- Taken back by the parent.
  perform pg_temp.ask(ss[1], k[1]);
  perform pg_temp.try(format('select public.junior_cancel_signup(%L)', pg_temp.sid(ss[1], k[1])));
  -- Beside one she approved and then removed.
  perform pg_temp.ask(ss[1], k[2]);
  select x.id into sg from public.junior_session_signups x where x.session_id = ss[1] and x.player_id = k[2];
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_decide_signup(%L, true)', sg));
  perform pg_temp.try(format('select public.admin_cancel_signup(%L)', sg));
  select coalesce(string_agg(x.child_first_name || ' ' || x.status, ','), 'NONE') into v from public.admin_junior_session_roster(ss[1]) x;
  insert into _probe_result values ('i1_taken_back_is_not_on_the_roster_a_removed_yes_is', 'Kid2 canceled', v);
  -- The session is canceled with one waiting and one Tara's Add made hers.
  perform pg_temp.as_user(KEN);
  perform pg_temp.ask(ss[2], k[1]); perform pg_temp.ask(ss[2], k[2]);
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_add_to_session(%L, %L)', ss[2], k[2]));
  perform public.admin_cancel_junior_session(ss[2]);
  select coalesce(string_agg(x.child_first_name || ' ' || x.status, ','), 'NONE') into v from public.admin_junior_session_roster(ss[2]) x;
  insert into _probe_result values ('i2_nor_after_the_session_is_canceled', 'Kid2 canceled', v);

  -- ============================================================ j her Add replaces her no
  perform pg_temp.as_user(KEN);
  perform pg_temp.ask(ss[3], k[1]);
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_decide_signup(%L, false)', pg_temp.sid(ss[3], k[1])));
  perform pg_temp.try(format('select public.admin_add_to_session(%L, %L)', ss[3], k[1]));
  perform pg_temp.try(format('select public.admin_cancel_signup(%L)', pg_temp.sid(ss[3], k[1])));
  perform pg_temp.as_user(KEN);
  select x.approval_status || '|' || coalesce(x.my_signup_status, 'null') into v from public.junior_sessions_for_child(k[1]) x where x.session_id = ss[3];
  insert into _probe_result values ('j1_a_later_remove_does_not_bring_the_no_back', 'approved|null', v);
  perform pg_temp.as_user(TARA);
  select count(*) into n from public.admin_junior_session_roster(ss[3]);
  insert into _probe_result values ('j2_and_the_roster_has_the_one_sign_up', '1', n::text);

  -- ============================================================ k approving the program while one waits
  perform pg_temp.as_user(KEN);
  perform pg_temp.ask(ss[4], k[3]);
  perform pg_temp.as_user(TARA);
  perform public.admin_preapprove_program(k[3], elite);
  insert into _probe_result values ('k1_still_waits_for_her_yes', 'requested', pg_temp.state(ss[4], k[3]));
  -- And a no to that one stands, though the program is approved: it is newer.
  perform pg_temp.try(format('select public.admin_decide_signup(%L, false)', pg_temp.sid(ss[4], k[3])));
  update public.program_approvals set decided_at = now() - interval '1 hour' where player_id = k[3];
  perform pg_temp.as_user(KEN);
  insert into _probe_result values ('k2_a_newer_no_stands', 'signup_declined', pg_temp.ask(ss[4], k[3]));
  select x.approval_status || '|' || x.my_signup_status into v from public.junior_sessions_for_child(k[3]) x where x.session_id = ss[4];
  insert into _probe_result values ('k3_and_the_card_says_so', 'declined|declined', v);

  -- ============================================================ l approved after a no
  perform pg_temp.ask(ss[5], k[4]);
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_decide_signup(%L, false)', pg_temp.sid(ss[5], k[4])));
  update public.junior_session_signups set decided_at = now() - interval '1 hour' where session_id = ss[5] and player_id = k[4];
  perform public.admin_preapprove_program(k[4], elite);
  perform pg_temp.as_user(KEN);
  select x.approval_status || '|' || coalesce(x.my_signup_status, 'null') into v from public.junior_sessions_for_child(k[4]) x where x.session_id = ss[5];
  insert into _probe_result values ('l1_the_card_offers_register_again', 'approved|null', v);
  insert into _probe_result values ('l2_and_the_child_goes_straight_in', 'in', split_part(pg_temp.ask(ss[5], k[4]), '/', 1));
  insert into _probe_result values ('l3_with_the_old_no_closed', 'canceled,in', pg_temp.state(ss[5], k[4]));

  -- ============================================================ m the session is over
  perform pg_temp.ask(ss[6], k[5]);
  select x.id into sg from public.junior_session_signups x where x.session_id = ss[6] and x.player_id = k[5];
  update public.junior_sessions set first_date = current_date - 8, last_date = current_date - 1 where id = ss[6];
  perform pg_temp.as_user(TARA);
  select count(*) into n from public.admin_junior_signup_requests() x where x.signup_id = sg;
  insert into _probe_result values ('m1_not_on_her_list', '0', n::text);
  insert into _probe_result values ('m2_no_yes', 'session_over', pg_temp.try(format('select public.admin_decide_signup(%L, true)', sg)));
  insert into _probe_result values ('m3_no_no', 'session_over', pg_temp.try(format('select public.admin_decide_signup(%L, false)', sg)));
  insert into _probe_result values ('m4_and_it_did_not_change', 'requested', pg_temp.state(ss[6], k[5]));
  select count(*) into n from public.notifications where entity_id = k[5] and type in ('session_signed_up', 'signup_declined');
  insert into _probe_result values ('m5_and_nobody_was_told', '0', n::text);
  perform pg_temp.as_user(KEN);
  select count(*) into n from public.my_junior_bookings() b where b.id = sg;
  insert into _probe_result values ('m6_and_it_left_the_bookings', '0', n::text);

  -- ============================================================ i again: the account is deleted
  perform pg_temp.ask(ss[1], k[5]);
  perform pg_temp.as_user(null);
  update public.accounts set deleted_at = now() where id = KEN;
  perform pg_temp.as_user(TARA);
  select coalesce(string_agg(x.child_first_name || ' ' || x.status, ','), 'NONE') into v from public.admin_junior_session_roster(ss[1]) x;
  insert into _probe_result values ('i3_nor_after_the_account_is_deleted', 'canceled/Kid2 canceled', pg_temp.state(ss[1], k[5]) || '/' || v);
end $$;

-- No count, cap or other child in what a parent calls, by its signature.
insert into _probe_result
select 'f10_no_count_columns_for_parents', '',
       coalesce(string_agg(p.proname, ', ' order by p.proname), '')
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace
   and p.proname in ('junior_sessions_for_child', 'my_junior_bookings', 'junior_sign_up', 'junior_cancel_signup')
   and pg_get_function_result(p.oid) ~* '(capacity|count|signed_up|spots|taken|remaining|waiting)';
-- Who may call the three new ones.
insert into _probe_result
select 'h_' || f.sig || '_' || r, case when r = 'authenticated' then 'true' else 'false' end,
       has_function_privilege(r, 'public.' || f.sig, 'execute')::text
  from unnest(array['admin_decide_signup(uuid, boolean)', 'admin_junior_signup_requests(uuid)', 'junior_cancel_signup(uuid)']) f(sig),
       unnest(array['anon', 'authenticated']) r
union all
select 'h_nobody_calls_junior_no_stands_' || r, 'false', has_function_privilege(r, 'public.junior_no_stands(uuid)', 'execute')::text
  from unnest(array['anon', 'authenticated']) r;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
