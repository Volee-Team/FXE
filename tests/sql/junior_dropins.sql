-- junior_dropins.sql
--
-- Juniors phase 2, drop-ins (decision 0063, 20261203000002). From the rules
-- John gave on 2026-11-30 and spec 02:
--
--   d1  A parent asks for one or more class dates of a session, full or
--       not, sign-up open or not. All dates or none. A second tap changes
--       nothing. The price is the drop-in price for the family's membership.
--   d2  A saved card, the junior waiver, the parent's own child.
--   d3  Same access for members and non-members to ask, any time once the
--       session is published (Tara, 2026-12-01, question 176: "Drop ins
--       anytime"). Orange Dot needs no approval, so a date with space is
--       approved at once, but only once this family could register for the
--       session (its member or public opening); before that it waits for
--       Tara. A drop-in-only session has no opening (decision 0070, pinned
--       in junior_dropins_follow_approval.sql).
--   d4  No program approval asked: a Junior Elite drop-in is Tara's call,
--       date by date.
--   d5  A child already signed up for the session does not also drop in.
--   d6  Tara approves or declines each date, once. A declined date is not
--       asked again (default, question 177).
--   d7  Pending requests hold no place: the day's numbers keep them apart.
--   d8  The parent cancels free any time before class starts; not after.
--   d9  No-show: Tara marks it on an approved drop-in once class started.
--   d10 Days off and Tara's edits never strand a live drop-in.
--   d11 A child with a drop-in still to come is not removed.
--   d12 Tara's lists refuse a parent; a parent never acts on another's.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;

-- A program's ages are junior_ages.sql's (decision 0065). This probe's
-- children have fixed birthdays and would age out of "Ages 6-10" with the
-- calendar, so the ages are cleared inside this rolled-back transaction.
update public.junior_programs set age_guidance = '';
create function pg_temp.try(q text) returns text language plpgsql as $f$
begin
  execute q;
  return 'ok';
exception when others then
  return sqlerrm;
end $f$;
create function pg_temp.val(q text) returns text language plpgsql as $f$
declare v text;
begin
  execute q into v;
  return v;
exception when others then
  return sqlerrm;
end $f$;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  KEN   constant uuid := '33333333-3333-3333-3333-333333333333';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  orange uuid; jre uuid;
  ava uuid; bea uuid; eli uuid; cal uuid; dee uuid;
  mon date; today date;
  s_full uuid; s_drop uuid; s_jre uuid; s_soon uuid; s_now uuid; s_closed uuid; s_dronly uuid;
  d1 uuid; d2 uuid; dnow uuid; n int; v text;
begin
  mon := current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7;
  today := (now() at time zone 'America/New_York')::date;
  select id into orange from public.junior_programs where name = 'Orange Dot';
  select id into jre    from public.junior_programs where name = 'Junior Elite';

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p2-dropins', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p2-dropins')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id in (MARIA, ROB);

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Drop', date '2016-01-01');
  select id into bea from public.add_my_child('Bea', 'Drop', date '2017-01-01');   -- never signed
  select id into eli from public.add_my_child('Eli', 'Drop', date '2015-01-01');
  perform public.accept_child_waiver(ava, 'p2-dropins', 'Maria Probe');
  perform public.accept_child_waiver(eli, 'p2-dropins', 'Maria Probe');
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cal', 'Drop', date '2016-02-02');
  perform public.accept_child_waiver(cal, 'p2-dropins', 'Rob Probe');
  perform pg_temp.as_user(KEN);
  select id into dee from public.add_my_child('Dee', 'Drop', date '2016-03-03');
  perform public.accept_child_waiver(dee, 'p2-dropins', 'Ken Probe');

  perform pg_temp.as_user(TARA);
  -- Cap 1, open to all.
  select id into s_full from public.admin_save_junior_session(null, orange, 'Full', mon, mon + 21, '16:00', '17:00',
      1, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_drop from public.admin_save_junior_session(null, orange, 'Day to day', mon, mon + 21, '15:00', '16:00',
      8, 16000, 18000, 2100, 2600, now() - interval '2 days', now() - interval '1 day', false);
  select id into s_jre from public.admin_save_junior_session(null, jre, 'JE', mon, mon + 21, '18:00', '19:00',
      8, 30000, 34000, 4000, 4500, now() - interval '2 days', now() - interval '1 day', true);
  -- Members now, everyone tomorrow.
  select id into s_soon from public.admin_save_junior_session(null, orange, 'Members now', mon, mon + 21, '16:00', '17:00',
      8, 16000, 18000, 2000, 2500, now() - interval '1 day', now() + interval '1 day', true);
  -- A class today that has started (00:00) and not ended (23:59), New York.
  select id into s_now from public.admin_save_junior_session(null, orange, 'Today', today, today, '00:00', '23:59',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(s) from unnest(array[s_full, s_drop, s_jre, s_soon, s_now]) s;

  -- Rob's Cal fills the cap-1 session.
  perform pg_temp.as_user(ROB);
  perform public.junior_sign_up(s_full, cal);

  -- ------------------------------------------------------------ d1
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('d1a_full_session_sign_up_refused', 'session_full',
    pg_temp.try(format('select public.junior_sign_up(%L, %L)', s_full, ava)));
  select string_agg(x.status || ':' || x.price_cents, ',' order by x.class_date) into v
    from public.junior_request_dropins(s_full, ava, array[mon, mon + 14]) x;
  insert into _probe_result values ('d1b_full_session_drop_in_requested', 'requested:2000,requested:2000', v);
  perform public.junior_request_dropins(s_full, ava, array[mon, mon + 14]);
  select count(*) into n from public.junior_dropins where player_id = ava;
  insert into _probe_result values ('d1c_second_tap_changes_nothing', '2', n::text);
  insert into _probe_result values ('d1d_one_bad_date_none_written', 'not_a_class_date',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s_full, ava,
                       array[mon + 21, mon + 1])));
  select count(*) into n from public.junior_dropins where player_id = ava;
  insert into _probe_result values ('d1e_still_two', '2', n::text);
  select string_agg(x.status || ':' || x.price_cents, ',') into v
    from public.junior_request_dropins(s_drop, eli, array[mon]) x;
  -- 0070: Orange Dot needs no approval and the date has space.
  insert into _probe_result values ('d1f_drop_in_only_session', 'approved:2100', v);
  perform pg_temp.as_user(ROB);
  select string_agg(x.status || ':' || x.price_cents, ',') into v
    from public.junior_request_dropins(s_drop, cal, array[mon + 7]) x;
  insert into _probe_result values ('d1g_nonmember_drop_in_price', 'approved:2600', v);
  insert into _probe_result values ('d1h_no_dates', 'dates_required',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s_drop, cal, '{}')));

  -- ------------------------------------------------------------ d2
  perform pg_temp.as_user(KEN);
  insert into _probe_result values ('d2a_no_card', 'card_required',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s_drop, dee, array[mon])));
  select count(*) into n from public.junior_dropins where player_id = dee;
  insert into _probe_result values ('d2b_and_nothing_written', '0', n::text);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('d2c_unsigned_child', 'junior_waiver_required',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s_drop, bea, array[mon])));
  select count(*) into n from public.junior_dropins where player_id = bea;
  insert into _probe_result values ('d2d_and_nothing_written', '0', n::text);
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('d2e_not_your_child', 'not_your_child',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s_drop, ava, array[mon])));
  select count(*) into n from public.junior_dropins where player_id = ava and session_id = s_drop;
  insert into _probe_result values ('d2f_and_nothing_written', '0', n::text);

  -- ------------------------------------------------------------ d3
  -- s_soon opened to members yesterday and opens to everyone tomorrow:
  -- Maria (a member) could register, so hers is approved at once; Rob
  -- could not yet, so his waits for Tara (decision 0070).
  -- mon + 21 so no later lookup by (child, mon) finds two rows.
  perform pg_temp.as_user(MARIA);
  v := pg_temp.val(format('select string_agg(x.status, '','') from public.junior_request_dropins(%L, %L, %L::date[]) x', s_soon, ava, array[mon + 21]));
  insert into _probe_result values ('d3a_member_asks_before_public_open', 'approved', v);
  perform pg_temp.as_user(ROB);
  v := pg_temp.val(format('select string_agg(x.status, '','') from public.junior_request_dropins(%L, %L, %L::date[]) x', s_soon, cal, array[mon + 21]));
  insert into _probe_result values ('d3b_nonmember_asks_before_public_open', 'requested', v);
  select count(*) into n from public.junior_dropins where session_id = s_soon;
  insert into _probe_result values ('d3c_two_rows_written', '2', n::text);
  -- Opening to members tomorrow: even a member asks Tara. Drop-in only,
  -- opening fields tomorrow too: no sign-up, so no window, approved.
  perform pg_temp.as_user(TARA);
  select id into s_closed from public.admin_save_junior_session(null, orange, 'Members tomorrow', mon, mon + 21, '18:00', '19:00',
      8, 16000, 18000, 2000, 2500, now() + interval '1 day', now() + interval '2 days', true);
  select id into s_dronly from public.admin_save_junior_session(null, orange, 'Drop-in tomorrow', mon, mon + 21, '19:00', '20:00',
      8, 16000, 18000, 2000, 2500, now() + interval '1 day', now() + interval '2 days', false);
  perform public.admin_publish_junior_session(s) from unnest(array[s_closed, s_dronly]) s;
  perform pg_temp.as_user(MARIA);
  v := pg_temp.val(format('select string_agg(x.status, '','') from public.junior_request_dropins(%L, %L, %L::date[]) x', s_closed, ava, array[mon + 21]));
  insert into _probe_result values ('d3d_member_asks_before_member_open', 'requested', v);
  v := pg_temp.val(format('select string_agg(x.status, '','') from public.junior_request_dropins(%L, %L, %L::date[]) x', s_dronly, eli, array[mon + 21]));
  insert into _probe_result values ('d3e_drop_in_only_before_any_opening', 'approved', v);

  -- ------------------------------------------------------------ d4
  perform pg_temp.as_user(ROB);
  v := pg_temp.val(format('select string_agg(x.status, '','') from public.junior_request_dropins(%L, %L, %L::date[]) x', s_jre, cal, array[mon]));
  insert into _probe_result values ('d4a_junior_elite_drop_in_without_approval', 'requested', v);
  select count(*) into n from public.program_approvals where player_id = cal;
  insert into _probe_result values ('d4b_no_approval_row_made', '0', n::text);

  -- ------------------------------------------------------------ d5
  insert into _probe_result values ('d5a_signed_up_child_no_drop_in', 'already_signed_up',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s_full, cal, array[mon])));
  select count(*) into n from public.junior_dropins where session_id = s_full and player_id = cal;
  insert into _probe_result values ('d5b_and_nothing_written', '0', n::text);

  -- ------------------------------------------------------------ d6
  select id into d1 from public.junior_dropins where player_id = ava and class_date = mon;
  select id into d2 from public.junior_dropins where player_id = ava and class_date = mon + 14;
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('d6a_parent_cannot_approve', 'not_authorized',
    pg_temp.try(format('select public.admin_decide_dropin(%L, true)', d1)));
  select status into v from public.junior_dropins where id = d1;
  insert into _probe_result values ('d6b_still_requested', 'requested', v);
  perform pg_temp.as_user(TARA);
  perform pg_temp.try(format('select public.admin_decide_dropin(%L, true)', d1));
  perform pg_temp.try(format('select public.admin_decide_dropin(%L, false)', d2));
  select string_agg(status || ':' || (decided_at is not null), ',' order by class_date) into v
    from public.junior_dropins where id in (d1, d2);
  insert into _probe_result values ('d6c_each_date_decided', 'approved:true,declined:true', v);
  -- Approving tells the parent in Tara's words (question 186); declining
  -- tells them in the words John approved 2026-12-10 (20261210000006).
  -- d1 is s_full's 16:00 class on mon, a Monday; d2 the Monday two weeks on.
  -- Exactly one notice about Ava with mon's words: Maria also holds the
  -- approval words of the dates approved when asked (decision 0070), so
  -- the check counts, about this child and this date only.
  select count(*) into n
    from public.notifications where account_id = MARIA and type = 'dropin_approved'
     and entity_type = 'player' and entity_id = ava
     and body = 'We have space on Monday, ' || trim(to_char(mon, 'Month')) || ' '
                || extract(day from mon)::int || ' at 4pm! See you then';
  insert into _probe_result values ('d6h_approval_tells_the_parent', '1', n::text);
  select string_agg(type || '|' || entity_type || '|' || (entity_id = ava) || '|' || body, ',') into v
    from public.notifications where account_id = MARIA and type = 'dropin_declined';
  insert into _probe_result values ('d6i_decline_tells_the_parent',
    'dropin_declined|player|true|Ava''s drop-in on Mon '
      || (array['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'])[extract(month from mon + 14)::int]
      || ' ' || extract(day from mon + 14)::int || ' wasn''t approved.', coalesce(v, 'NONE'));
  insert into _probe_result values ('d6d_decided_once', 'dropin_not_open',
    pg_temp.try(format('select public.admin_decide_dropin(%L, true)', d2)));
  select status into v from public.junior_dropins where id = d2;
  insert into _probe_result values ('d6e_decline_stands', 'declined', v);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('d6f_declined_date_not_asked_again', 'dropin_declined',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s_full, ava, array[mon + 14])));
  select count(*) into n from public.junior_dropins where player_id = ava and class_date = mon + 14;
  insert into _probe_result values ('d6g_still_one_row', '1', n::text);

  -- ------------------------------------------------------------ d7
  perform public.junior_request_dropins(s_full, eli, array[mon]);
  perform pg_temp.as_user(TARA);
  select x.capacity || '/' || x.signed_up || '/' || x.dropins_approved || '/' || x.dropins_requested into v
    from public.admin_junior_session_days(s_full) x where x.class_date = mon;
  insert into _probe_result values ('d7a_requests_apart_from_the_cap', '1/1/1/1', v);
  -- Pending requests take no place: the cap-1 session is full with Cal
  -- alone, and approving Eli is Tara's call past it.
  select id into d2 from public.junior_dropins where player_id = eli and session_id = s_full and class_date = mon;
  perform pg_temp.try(format('select public.admin_decide_dropin(%L, true)', d2));
  select x.dropins_approved::text into v from public.admin_junior_session_days(s_full) x where x.class_date = mon;
  insert into _probe_result values ('d7b_tara_approves_past_the_cap', '2', v);

  -- ------------------------------------------------------------ d8
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('d8a_not_your_childs_drop_in', 'not_your_child',
    pg_temp.try(format('select public.junior_cancel_dropin(%L)', d1)));
  select status into v from public.junior_dropins where id = d1;
  insert into _probe_result values ('d8b_still_approved', 'approved', v);
  perform pg_temp.as_user(MARIA);
  v := pg_temp.val(format('select x.status from public.junior_cancel_dropin(%L) x', d1));
  insert into _probe_result values ('d8c_approved_canceled_before_class', 'canceled', v);
  insert into _probe_result values ('d8d_twice', 'dropin_not_open',
    pg_temp.try(format('select public.junior_cancel_dropin(%L)', d1)));
  -- Today's class has started: no cancel, no new request.
  perform pg_temp.as_user(null);
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents)
  values (s_now, ava, MARIA, today, 'approved', true, 2000) returning id into dnow;
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('d8e_after_start_no_cancel', 'class_started',
    pg_temp.try(format('select public.junior_cancel_dropin(%L)', dnow)));
  select status into v from public.junior_dropins where id = dnow;
  insert into _probe_result values ('d8f_still_approved', 'approved', v);
  insert into _probe_result values ('d8g_no_request_after_start', 'class_started',
    pg_temp.try(format('select public.junior_request_dropins(%L, %L, %L::date[])', s_now, eli, array[today])));

  -- ------------------------------------------------------------ d9
  perform pg_temp.as_user(TARA);
  select id into d2 from public.junior_dropins where player_id = eli and session_id = s_full and class_date = mon;
  insert into _probe_result values ('d9a_no_show_before_start', 'class_not_started',
    pg_temp.try(format('select public.admin_set_dropin_no_show(%L, true)', d2)));
  perform pg_temp.try(format('select public.admin_set_dropin_no_show(%L, true)', dnow));
  select no_show::text into v from public.junior_dropins where id = dnow;
  insert into _probe_result values ('d9b_no_show_marked', 'true', v);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('d9c_parent_cannot_mark', 'not_authorized',
    pg_temp.try(format('select public.admin_set_dropin_no_show(%L, false)', dnow)));

  -- ------------------------------------------------------------ d10
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('d10a_no_day_off_over_a_drop_in', 'date_has_dropins',
    pg_temp.try(format('select public.admin_add_session_skip(%L, %L)', s_full, mon)));
  select count(*) into n from public.junior_session_skips where session_id = s_full;
  insert into _probe_result values ('d10b_and_no_skip', '0', n::text);
  insert into _probe_result values ('d10c_no_edit_that_strands_one', 'date_has_dropins',
    pg_temp.try(format('select public.admin_save_junior_session(%L, %L, %L, %L, %L, %L, %L, 1, 16000, 18000, 2000, 2500, now() - interval ''2 days'', now() - interval ''1 day'', true)',
                       s_full, orange, 'Full', mon + 7, mon + 21, '16:00', '17:00')));
  select first_date::text into v from public.junior_sessions where id = s_full;
  insert into _probe_result values ('d10d_session_unchanged', mon::text, v);

  -- ------------------------------------------------------------ d11
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('d11a_child_with_drop_in_not_removed', 'child_has_upcoming',
    pg_temp.try(format('select public.remove_my_child(%L)', eli)));
  select is_active::text into v from public.players where id = eli;
  insert into _probe_result values ('d11b_still_active', 'true', v);

  -- ------------------------------------------------------------ d12
  insert into _probe_result values ('d12a_parent_no_tara_list', 'not_authorized',
    pg_temp.try('select public.admin_junior_dropins(null)'));
  perform pg_temp.as_user(ROB);
  select count(*) into n from public.my_junior_bookings() b where b.kind = 'dropin' and b.child_id <> cal;
  insert into _probe_result values ('d12b_rob_sees_only_his', '0', n::text);
  perform pg_temp.as_user(TARA);
  select count(*) into n from public.admin_junior_dropins(null) x where x.status = 'requested';
  -- Still asking: Cal's Junior Elite date, Cal's s_soon date (before his
  -- opening) and Ava's s_closed date (before hers). s_drop's, Ava's s_soon
  -- and Eli's s_dronly were approved at once (decision 0070).
  insert into _probe_result values ('d12c_tara_sees_requests', '3', n::text);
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
