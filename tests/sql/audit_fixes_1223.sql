-- audit_fixes_1223.sql
--
-- Six small rules from the audit of 2026-12-23 (20261223000008 to ...12).
--
--   f  Tara finds a player by "First Last", with a stray space or in small
--      letters; one name still works, and a name nobody has finds nobody.
--   p  pro_week says who is a child, in its last column; a pro's Late cancel
--      on a child is not_authorized and changes nothing; on an adult it works.
--   n  a pro's note on a walk-in in the app comes with the drop-in.
--   m  a clinic message is refused empty or over 2,000 characters, and
--      writes and tells nothing; 2,000 is sent.
--   l  a name stops at 60 characters and a phone at 40, on the two ways in
--      (sign-up, an edit); a card saved on an old long row still saves.
--   c  courts live: a member who is no longer one sees and cancels their own
--      booking, books nothing, and touches nobody else's.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
grant all on _probe_result to authenticated, anon;
-- Runs one statement as a signed-in person: 'ok:<value>' or 'err:<message>'.
create function pg_temp.as_user(p_uid uuid, p_sql text) returns text language plpgsql as $f$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  begin
    execute p_sql into r;
    r := 'ok:' || coalesce(r, '');
  exception when others then
    r := 'err:' || sqlerrm;
  end;
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  return r;
end $f$;
-- The same as the owner, for fixtures and for reading state back.
create function pg_temp.q(p_sql text) returns text language plpgsql as $f$
declare r text;
begin
  execute p_sql into r;
  return coalesce(r, '<null>');
exception when others then
  return 'err:' || sqlerrm;
end $f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  NEWBIE constant uuid := '12121212-0000-0000-0000-000000001223';
  MARIA_P constant uuid := 'a0000000-0000-0000-0000-000000000001';
  find text := 'select string_agg(first_name, '','' order by first_name) from public.search_players(%L)';
  c uuid; c_jr uuid; kid uuid; r_a uuid; r_k uuid; orange uuid; s uuid; b uuid; b_ken uuid; today date; n0 text; noon timestamptz;
begin
  today := (now() at time zone 'America/New_York')::date;
  noon := (today + time '12:00') at time zone 'America/New_York';

  -- ------------------------------------------------------------ f
  insert into _probe_result values ('f1_full_name', 'ok:Maria', pg_temp.as_user(TARA, format(find, 'Maria Alvarez')));
  insert into _probe_result values ('f2_stray_spaces_small_letters', 'ok:Maria', pg_temp.as_user(TARA, format(find, ' maria  alvarez ')));
  insert into _probe_result values ('f3_last_name_alone', 'ok:Maria', pg_temp.as_user(TARA, format(find, 'Alvarez')));
  insert into _probe_result values ('f4_nobody_by_that_name', 'ok:', pg_temp.as_user(TARA, format(find, 'Maria Whitfield')));
  insert into _probe_result values ('f5_a_player_cannot_search', 'err:not_authorized', pg_temp.as_user(MARIA, format(find, 'Maria Alvarez')));

  -- ------------------------------------------------------------ p
  insert into public.players (account_id, kind, first_name, last_name, date_of_birth) values (MARIA, 'junior', 'Kit', 'Probe', current_date - interval '9 years') returning id into kid;
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, internal_capacity, status)
  values ('Week adult', 'coed', noon, noon + interval '1 hour', 60, now() - interval '9 days', now() - interval '8 days', 8, 'published') returning id into c;
  insert into public.clinics (name, audience, starts_at, ends_at, duration_minutes, member_opens_at, public_opens_at, internal_capacity, status)
  values ('Week junior', 'juniors', noon, noon + interval '1 hour', 60, now() - interval '9 days', now() - interval '8 days', 8, 'published') returning id into c_jr;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes) values (c, MARIA_P, 'in', 'admin', 1800, true, 60) returning id into r_a;
  insert into public.registrations (clinic_id, player_id, status, source, price_cents_charged, was_member, duration_minutes) values (c_jr, kid, 'in', 'admin', 1800, true, 60) returning id into r_k;
  insert into _probe_result values ('p1_who_is_a_child', 'ok:Kit junior, Maria adult',
    pg_temp.as_user(CASEY, format('select string_agg(first_name || '' '' || kind, '', '' order by first_name) from public.pro_week() where clinic_id in (%L, %L)', c, c_jr)));
  insert into _probe_result values ('p2_kind_is_the_last_column', 'kind',
    (select p.proargnames[array_length(p.proargnames, 1)] from pg_proc p where p.oid = 'public.pro_week()'::regprocedure));
  insert into _probe_result values ('p3_a_player_cannot_read_the_week', 'err:not_authorized', pg_temp.as_user(MARIA, 'select count(*) from public.pro_week()'));
  insert into _probe_result values ('p4_signed_out_cannot_either', 'false', has_function_privilege('anon', 'public.pro_week()', 'EXECUTE')::text);
  insert into _probe_result values ('p5_late_cancel_on_a_child_is_taras', 'err:not_authorized', pg_temp.as_user(CASEY, format('select public.pro_mark_late_cancel(%L, ''x'')::text', r_k)));
  insert into _probe_result values ('p6_and_the_child_is_still_in', 'in/false', pg_temp.q(format('select status || ''/'' || late_cancel from public.registrations where id = %L', r_k)));
  update public.app_settings set value = '48' where key = 'cancel_cutoff_hours';
  insert into _probe_result values ('p7_on_an_adult_it_works', 'ok:', pg_temp.as_user(CASEY, format('select public.pro_mark_late_cancel(%L, ''x'')::text', r_a)));

  -- ------------------------------------------------------------ n
  select id into orange from public.junior_programs where name = 'Orange Dot';
  insert into public.junior_sessions (program_id, title, first_date, last_date, start_time, end_time, capacity, member_price_cents, nonmember_price_cents,
      dropin_member_price_cents, dropin_nonmember_price_cents, member_opens_at, public_opens_at, status, published_at)
  values (orange, 'Notes', today, today + 14, '16:00', '17:00', 8, 9000, 9000, 2000, 2500, now() - interval '20 days', now() - interval '19 days', 'published', now()) returning id into s;
  perform pg_temp.as_user(CASEY, format('select public.pro_add_walkin(%L, %L, %L, null, null, null, null, ''left early, hurt wrist'')', s, today, kid));
  insert into _probe_result values ('n1_the_note_reaches_tara', 'ok:Kit|left early, hurt wrist',
    pg_temp.as_user(TARA, format('select child_first_name || ''|'' || walkin_note from public.admin_junior_dropins(%L)', s)));
  insert into _probe_result values ('n2_a_pro_cannot_read_her_list', 'err:not_authorized', pg_temp.as_user(CASEY, format('select count(*) from public.admin_junior_dropins(%L)', s)));
  insert into _probe_result values ('n3_nor_signed_out', 'false', has_function_privilege('anon', 'public.admin_junior_dropins(uuid)', 'EXECUTE')::text);

  -- ------------------------------------------------------------ m
  n0 := pg_temp.q('select (select count(*) from public.clinic_messages) || ''|'' || (select count(*) from public.notifications)');
  insert into _probe_result values ('m1_empty', 'err:message_empty', pg_temp.as_user(TARA, format('select id from public.send_clinic_message(%L, ''everyone'', %L)', c_jr, E' \n ')));
  insert into _probe_result values ('m2_too_long', 'err:message_too_long', pg_temp.as_user(TARA, format('select id from public.send_clinic_message(%L, ''everyone'', %L)', c_jr, repeat('a', 2001))));
  insert into _probe_result values ('m3_nothing_written_or_sent', n0, pg_temp.q('select (select count(*) from public.clinic_messages) || ''|'' || (select count(*) from public.notifications)'));
  insert into _probe_result values ('m4_two_thousand_goes', 'ok:2000', pg_temp.as_user(TARA, format('select length(body) from public.send_clinic_message(%L, ''everyone'', %L)', c_jr, repeat('a', 2000))));

  -- ------------------------------------------------------------ l
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at)
  values (NEWBIE, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'newbie1223@fxe.test', 'x', now(), now(), now());
  perform pg_temp.as_user(NEWBIE, format('select public.create_my_account(%L, %L, %L)', repeat('f', 5000), repeat('l', 5000), repeat('9', 5000)));
  insert into _probe_result values ('l1_sign_up_is_cut_not_refused', '60/60/40/60/60',
    pg_temp.q(format('select length(a.first_name) || ''/'' || length(a.last_name) || ''/'' || length(a.phone) || ''/'' || length(p.first_name) || ''/'' || length(p.last_name)
                        from public.accounts a join public.players p on p.account_id = a.id where a.id = %L', NEWBIE)));
  perform pg_temp.as_user(MARIA, format('update public.accounts set phone = %L where id = %L returning ''x''', repeat('8', 500), MARIA));
  perform pg_temp.as_user(MARIA, format('update public.players set first_name = %L where id = %L returning ''x''', repeat('m', 500), MARIA_P));
  insert into _probe_result values ('l2_an_edit_is_cut', '40/60',
    pg_temp.q(format('select length(a.phone) || ''/'' || length(p.first_name) from public.accounts a join public.players p on p.account_id = a.id and p.kind = ''adult'' where a.id = %L', MARIA)));
  alter table public.accounts disable trigger user;
  update public.accounts set first_name = repeat('k', 100) where id = KEN;
  alter table public.accounts enable trigger user;
  update public.accounts set card_last4 = '4242' where id = KEN;
  insert into _probe_result values ('l3_an_old_long_row_still_saves_a_card', '4242/100', pg_temp.q(format('select card_last4 || ''/'' || length(first_name) from public.accounts where id = %L', KEN)));

  -- ------------------------------------------------------------ c
  update public.app_settings set value = 'true' where key = 'courts_live';
  insert into public.court_bookings (court, account_id, starts_at, ends_at, status) values (1, ROB, now() + interval '2 days', now() + interval '2 days 1 hour', 'booked') returning id into b;
  insert into public.court_bookings (court, account_id, starts_at, ends_at, status) values (2, KEN, now() + interval '2 days', now() + interval '2 days 1 hour', 'booked') returning id into b_ken;
  insert into _probe_result values ('c1_a_non_member_sees_only_their_own', 'ok:' || b, pg_temp.as_user(ROB, 'select string_agg(id::text, '','') from public.my_court_bookings()'));
  insert into _probe_result values ('c2_but_books_nothing', 'err:members_only', pg_temp.as_user(ROB, format('select public.book_court(3, %L, 60)::text', noon + interval '2 days')));
  insert into _probe_result values ('c3_not_someone_elses', 'err:not_cancelable', pg_temp.as_user(ROB, format('select public.cancel_court_booking(%L)::text', b_ken)));
  insert into _probe_result values ('c4_cancels_their_own', 'ok:', pg_temp.as_user(ROB, format('select public.cancel_court_booking(%L)::text', b)));
  insert into _probe_result values ('c5_the_court_is_free', 'canceled|booked', pg_temp.q(format('select (select status from public.court_bookings where id = %L) || ''|'' || (select status from public.court_bookings where id = %L)', b, b_ken)));
  insert into _probe_result values ('c6_signed_out_cannot', 'false', (has_function_privilege('anon', 'public.my_court_bookings()', 'EXECUTE') or has_function_privilege('anon', 'public.cancel_court_booking(uuid)', 'EXECUTE'))::text);
end $$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    when expected ~ '[A-Za-z]' and strpos(actual, expected) > 0 then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
