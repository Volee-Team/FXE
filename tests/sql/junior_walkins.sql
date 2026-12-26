-- junior_walkins.sql
--
-- Juniors phase 3, part 2 (20261210000005). Written from Tara's spec, section
-- 05, and question 194, not from the code:
--
--   "Add Walk-In -> Select existing child OR enter child name, parent name and
--   parent phone -> Record attendance. Include an optional note. A child can
--   be recorded without the parent completing signup courtside. New walk-ins
--   go to Tara's Action Needed list as Payment follow-up needed ... Link
--   captured attendance to the eventual child profile without duplicating the
--   attendance or charge."
--   194 (John, 2026-12-10, "yes"): a child already in the app shows up for
--   Tara as a drop-in at the drop-in price; a child not in the app waits on
--   Action Needed until she links it, and then it becomes that drop-in.
--
--   k1-k4  an existing child: one approved drop-in at the family's drop-in
--          price (Maria a member: $20; Rob not: $25), never two; a child
--          signed up for the session gets none; a drop-in already asked for
--          that day is approved, not doubled.
--   k5-k8  a new child: on the pro's class as a walk-in with what the pro
--          typed; the same name twice, no parent, no name, not today: refused.
--   k9-k13 Tara's Action Needed, the link (once, never twice, reusing a
--          drop-in the child already has) and the removal (kept, hard rule 4).
--   k14-   who may: a parent never; a pro never reads Tara's list or sets a
--          price; nobody reads the table; anon executes nothing.
-- Every expected value is the literal answer of the rule.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.try(q text) returns text language plpgsql as $f$
begin
  execute q;
  return 'ok';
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
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';
  orange uuid;
  ava uuid; eli uuid; cal uuid; zoe uuid; dee uuid; old uuid; twin1 uuid; twin2 uuid;
  today date; dob date;
  s_now uuid; s_tom uuid;
  w_eli uuid; w_zoe uuid; w_max uuid; w_rem uuid; d uuid;
  n int; v text;
begin
  today := (now() at time zone 'America/New_York')::date;
  dob := (today - interval '10 years 1 month')::date;
  select id into orange from public.junior_programs where name = 'Orange Dot';

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p3-walkin', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p3-walkin')
  on conflict (key) do update set value = excluded.value;
  update public.accounts set stripe_customer_id = 'cus_probe_' || left(id::text, 4), card_last4 = '4242'
   where id in (MARIA, ROB);

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Walk', dob);
  select id into eli from public.add_my_child('Eli', 'Walk', dob);
  perform public.accept_child_waiver(ava, 'p3-walkin', 'Maria Probe');
  perform public.accept_child_waiver(eli, 'p3-walkin', 'Maria Probe');
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cal', 'Walk', dob);
  perform public.accept_child_waiver(cal, 'p3-walkin', 'Rob Probe');

  perform pg_temp.as_user(TARA);
  -- Today all day, and a session whose only class is tomorrow. Drop-in
  -- prices: members $20, everyone else $25.
  select id into s_now from public.admin_save_junior_session(null, orange, 'WalkNow', today, today + 7, '00:00', '23:59',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  select id into s_tom from public.admin_save_junior_session(null, orange, 'WalkTom', today + 1, today + 1, '00:00', '23:59',
      8, 16000, 18000, 2000, 2500, now() - interval '2 days', now() - interval '1 day', true);
  perform public.admin_publish_junior_session(s) from unnest(array[s_now, s_tom]) s;

  perform pg_temp.as_user(MARIA);
  perform public.junior_sign_up(s_now, ava);
  -- Cal asked for next week's class; moved to today below, data only (a
  -- started class takes no request).
  perform pg_temp.as_user(ROB);
  perform public.junior_request_dropins(s_now, cal, array[today + 7]);
  select id into dee from public.add_my_child('Dee', 'Walk', dob);
  perform public.accept_child_waiver(dee, 'p3-walkin', 'Rob Probe');
  perform public.junior_request_dropins(s_now, dee, array[today + 7]);
  select id into old from public.add_my_child('Old', 'Walk', (today - interval '15 years 1 month')::date);
  select id into twin2 from public.add_my_child('Sam', 'Twin', dob);
  perform pg_temp.as_user(MARIA);
  select id into twin1 from public.add_my_child('Sam', 'Twin', dob);
  perform pg_temp.as_user(null);
  update public.junior_dropins set class_date = today where player_id in (cal, dee) and session_id = s_now;
  -- Orange Dot approves a date with space when asked (decision 0070); k4 is
  -- about a date still waiting for Tara, so Cal's is put back to asking.
  update public.junior_dropins set status = 'requested', decided_at = null where player_id = cal and session_id = s_now;
  -- Tara approves Dee's and declines Old's (data: a started class takes no
  -- request, and Old is outside Orange Dot's ages for a parent).
  update public.junior_dropins set status = 'approved', decided_at = now(), decided_by = TARA where player_id = dee;
  insert into public.junior_dropins (session_id, player_id, account_id, class_date, status, was_member, price_cents, decided_at, decided_by)
  values (s_now, twin2, ROB, today, 'declined', false, 2500, now(), TARA);

  -- ------------------------------------------------------------ k1-k4
  perform pg_temp.as_user(CASEY);
  w_eli := public.pro_add_walkin(s_now, today, eli, null, null, null, null, 'Came with Ava');
  select string_agg(x.status || '|' || x.price_cents || '|' || x.was_member, ',') into v
    from public.junior_dropins x where x.player_id = eli and x.session_id = s_now and x.class_date = today;
  insert into _probe_result values ('k1_known_child_is_an_approved_dropin_at_her_price', 'approved|2000|true', coalesce(v, '-'));
  perform public.pro_add_walkin(s_now, today, eli);
  select (select count(*) from public.junior_dropins x where x.player_id = eli and x.session_id = s_now and x.class_date = today)
         || '|' || (select count(*) from public.junior_walkins w where w.player_id = eli and w.removed_at is null) into v;
  insert into _probe_result values ('k2_twice_is_still_one', '1|1', v);
  perform public.pro_add_walkin(s_now, today, ava);
  select (select count(*) from public.junior_dropins x where x.player_id = ava and x.session_id = s_now)
         || '|' || (select count(*) from public.junior_walkins w where w.player_id = ava and w.dropin_id is null) into v;
  insert into _probe_result values ('k3_signed_up_child_needs_no_dropin', '0|1', v);
  perform public.pro_add_walkin(s_now, today, cal);
  select count(*) || '|' || string_agg(x.status || '|' || x.price_cents, ',') into v
    from public.junior_dropins x where x.player_id = cal and x.session_id = s_now and x.class_date = today;
  insert into _probe_result values ('k4_asked_already_is_approved_not_doubled', '1|approved|2500', v);

  -- ------------------------------------------------------------ k5-k8
  w_zoe := public.pro_add_walkin(s_now, today, null, ' Zoe ', 'Newkid', 'Pat Newkid', '704-555-0199', null);
  select string_agg(w.kind || '|' || w.first_name || '|' || w.last_name || '|' || w.parent_first_name || '|' || w.parent_phone
                    || '|' || coalesce(w.child_id::text, 'none'), ',') into v
    from public.pro_junior_week() w where w.session_id = s_now and w.class_date = today and w.kind = 'walkin';
  insert into _probe_result values ('k5_new_child_on_the_pros_class', 'walkin|Zoe|Newkid|Pat Newkid|704-555-0199|none', coalesce(v, '-'));
  select count(*) into n from public.pro_junior_week() w where w.session_id = s_now and w.class_date = today and w.kind = 'walkin';
  insert into _probe_result values ('k5b_one_walkin_row', '1', n::text);
  insert into _probe_result values ('k6_same_new_child_twice', 'walkin_already_added',
    pg_temp.try(format('select public.pro_add_walkin(%L, %L, null, %L, %L, %L, %L)', s_now, today, 'zoe', 'NEWKID', 'Pat', '1')));
  insert into _probe_result values ('k7a_no_parent_phone', 'parent_required',
    pg_temp.try(format('select public.pro_add_walkin(%L, %L, null, %L, %L, %L, %L)', s_now, today, 'Ned', 'Nophone', 'Pat', ' ')));
  insert into _probe_result values ('k7b_no_name', 'name_required',
    pg_temp.try(format('select public.pro_add_walkin(%L, %L, null, %L, %L, %L, %L)', s_now, today, '', 'Last', 'Pat', '1')));
  insert into _probe_result values ('k8a_not_a_class_today', 'not_today',
    pg_temp.try(format('select public.pro_add_walkin(%L, %L, %L)', s_tom, today, eli)));
  insert into _probe_result values ('k8b_not_today', 'not_today',
    pg_temp.try(format('select public.pro_add_walkin(%L, %L, %L)', s_now, today + 7, eli)));

  -- ------------------------------------------------------------ k9-k13
  perform pg_temp.as_user(TARA);
  select string_agg(w.child_first_name || ' ' || w.child_last_name || '|' || w.parent_name || '|' || w.parent_phone
                    || '|' || w.program_name || '|' || w.added_by_name, ',') into v
    from public.admin_junior_walkins() w where w.session_id = s_now;
  insert into _probe_result values ('k9_tara_sees_only_the_new_child', 'Zoe Newkid|Pat Newkid|704-555-0199|Orange Dot|Casey Park', coalesce(v, '-'));
  select count(*) into n from public.admin_junior_walkins() w where w.session_id = s_now;
  insert into _probe_result values ('k9b_one_waiting', '1', n::text);
  -- The parent signs up later and adds the child; Tara links the walk-in.
  perform pg_temp.as_user(MARIA);
  select id into zoe from public.add_my_child('Zoe', 'Newkid', dob);
  perform pg_temp.as_user(TARA);
  d := public.admin_link_walkin(w_zoe, zoe);
  select string_agg(x.status || '|' || x.price_cents || '|' || (x.id = d), ',') into v
    from public.junior_dropins x where x.player_id = zoe and x.session_id = s_now and x.class_date = today;
  insert into _probe_result values ('k10_linked_becomes_her_dropin', 'approved|2000|true', coalesce(v, '-'));
  select (select count(*) from public.admin_junior_walkins() w where w.session_id = s_now) || '|'
      || (select count(*) from public.junior_walkins w where w.id = w_zoe and w.player_id = zoe and w.linked_at is not null) into v;
  insert into _probe_result values ('k10b_off_the_list_and_linked', '0|1', v);
  insert into _probe_result values ('k11_linked_once_never_twice', 'walkin_already_linked',
    pg_temp.try(format('select public.admin_link_walkin(%L, %L)', w_zoe, zoe)));
  select count(*) into n from public.junior_dropins x where x.player_id = zoe and x.session_id = s_now;
  insert into _probe_result values ('k11b_still_one_dropin', '1', n::text);
  -- A walk-in typed by hand for a child who already has today's approved
  -- drop-in (Dee, asked by her parent): the link reuses it.
  perform pg_temp.as_user(CASEY);
  w_max := public.pro_add_walkin(s_now, today, null, 'Dee', 'Typed', 'Rob Delgado', '704-555-0103');
  perform pg_temp.as_user(TARA);
  d := public.admin_link_walkin(w_max, dee);
  select count(*) || '|' || bool_and(x.id = d) || '|' || min(x.price_cents) into v
    from public.junior_dropins x where x.player_id = dee and x.session_id = s_now and x.class_date = today;
  insert into _probe_result values ('k12_link_reuses_the_childs_dropin', '1|true|2500', v);
  -- A typed walk-in for a child already walked in today (Eli): one record a
  -- child, so the link is refused and Tara removes the extra.
  perform pg_temp.as_user(CASEY);
  w_max := public.pro_add_walkin(s_now, today, null, 'Eli', 'Again', 'Maria Alvarez', '704-555-0101');
  perform pg_temp.as_user(TARA);
  insert into _probe_result values ('k12b_link_to_a_child_already_on_the_class', 'walkin_already_added',
    pg_temp.try(format('select public.admin_link_walkin(%L, %L)', w_max, eli)));
  -- Removal: off her list, the row kept.
  perform pg_temp.as_user(CASEY);
  w_rem := public.pro_add_walkin(s_now, today, null, 'Rem', 'Mistake', 'Pat', '1');
  perform pg_temp.as_user(TARA);
  perform public.admin_remove_walkin(w_rem);
  select (select count(*) from public.admin_junior_walkins() w where w.walkin_id = w_rem) || '|'
      || (select count(*) from public.junior_walkins w where w.id = w_rem and w.removed_at is not null) into v;
  insert into _probe_result values ('k13_removed_off_the_list_and_kept', '0|1', v);
  insert into _probe_result values ('k13b_a_linked_one_is_not_removed', 'walkin_not_found',
    pg_temp.try(format('select public.admin_remove_walkin(%L)', w_zoe)));

  -- ------------------------------------------------------------ k19-k21
  -- A pro does not overrule Tara: a child she declined for today (Sam on
  -- Rob's account) is refused (question 195, default) and nothing is made.
  perform pg_temp.as_user(CASEY);
  insert into _probe_result values ('k19_declined_today_is_hers', 'dropin_declined',
    pg_temp.try(format('select public.pro_add_walkin(%L, %L, %L)', s_now, today, twin2)));
  select count(*) into n from public.junior_dropins x where x.player_id = twin2 and x.status = 'approved';
  insert into _probe_result values ('k19b_nothing_made', '0', n::text);
  -- A child outside the program's ages is Tara's alone to add (decision 0065).
  insert into _probe_result values ('k20_outside_the_ages_is_hers', 'age_out_of_range',
    pg_temp.try(format('select public.pro_add_walkin(%L, %L, %L)', s_now, today, old)));
  perform pg_temp.as_user(TARA);
  perform public.pro_add_walkin(s_now, today, old);
  select count(*) into n from public.junior_dropins x where x.player_id = old and x.status = 'approved';
  insert into _probe_result values ('k20b_tara_may', '1', n::text);
  -- Two different children with one name each get their own walk-in.
  perform pg_temp.as_user(CASEY);
  perform public.pro_add_walkin(s_now, today, twin1);
  perform pg_temp.as_user(TARA);
  perform public.pro_add_walkin(s_now, today, twin2);
  select count(*) into n from public.junior_walkins w
   where w.session_id = s_now and w.player_id in (twin1, twin2) and w.removed_at is null;
  insert into _probe_result values ('k21_same_name_two_children', '2', n::text);

  -- ------------------------------------------------------------ k14-
  perform pg_temp.as_user(CASEY);
  select string_agg(c.first_name || ' ' || c.last_name || '|' || c.age || '|' || c.parent_first_name, ',') into v
    from public.pro_walkin_children('eli wa') c;
  insert into _probe_result values ('k14_pro_finds_a_child_by_name', 'Eli Walk|10|Maria', coalesce(v, '-'));
  select count(*) into n from public.pro_walkin_children('e');
  insert into _probe_result values ('k14b_one_letter_finds_nothing', '0', n::text);
  insert into _probe_result values ('k15_pro_cannot_read_taras_list', 'not_authorized',
    pg_temp.try('select * from public.admin_junior_walkins()'));
  insert into _probe_result values ('k15b_pro_cannot_link', 'not_authorized',
    pg_temp.try(format('select public.admin_link_walkin(%L, %L)', w_eli, eli)));
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('k16_parent_cannot_add', 'not_authorized',
    pg_temp.try(format('select public.pro_add_walkin(%L, %L, %L)', s_now, today, eli)));
  insert into _probe_result values ('k16b_parent_cannot_search', 'not_authorized',
    pg_temp.try('select * from public.pro_walkin_children(''Walk'')'));
  perform pg_temp.as_user(null);
  -- A pro never sets a price (spec 05, "Only Tara controls money").
  select coalesce(string_agg(a, ','), '') into v
    from unnest((select proargnames from pg_proc where oid = 'public.pro_add_walkin(uuid, date, uuid, text, text, text, text, text)'::regprocedure)) a
   where a ~ '(price|cent|amount|fee)';
  insert into _probe_result values ('k17_no_price_argument', '', v);
  select (has_table_privilege('authenticated', 'public.junior_walkins', 'select')
       or has_table_privilege('authenticated', 'public.junior_walkins', 'insert')
       or has_table_privilege('anon', 'public.junior_walkins', 'select'))::text into v;
  insert into _probe_result values ('k18_nobody_reads_the_table', 'false', v);
  select (has_function_privilege('anon', 'public.pro_add_walkin(uuid, date, uuid, text, text, text, text, text)', 'execute')
       or has_function_privilege('anon', 'public.admin_link_walkin(uuid, uuid)', 'execute')
       or has_function_privilege('authenticated', 'public.junior_walkin_dropin(uuid, date, uuid)', 'execute'))::text into v;
  insert into _probe_result values ('k18b_function_grants', 'false', v);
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
