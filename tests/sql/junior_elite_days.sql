-- junior_elite_days.sql
--
-- Elite by the day (decision 0063, 20261201000002). John, 2026-11-30:
-- "Elite should be sign up by the day, meaning only 12 people can come, and
-- is by drop in basis only, like it's kinda like the adults: reg opens on
-- Thursday for the following week and on Friday it opens for nonmembers."
-- And, answered the same day: when an Elite day is full, the Waitlist, as
-- for adults. So an Elite day is a juniors clinic tied to its program:
--
--   e1  Its windows default exactly as an adult clinic's: members Thursday
--       08:00 New York before the service week, everyone Friday 12:00.
--   e2  Only a juniors clinic carries a program.
--   e3  A program that needs approval admits only an approved child, by
--       Register and by a late request alike; Tara places anyone.
--   e4  Like the adults: a member family's child is in while there is room
--       in the members' window; a non-member's child waits for Friday noon;
--       after it, and when full, the Waitlist.
--   e5  The price is the family's: member or not by the parent's
--       membership, and it follows Tara's change while unpaid.
--   e6  The apps already on phones see no juniors clinic and no child's
--       registration (phase 0); the new read shows the child's own price,
--       opening and status, never a count, and only to the child's parent.
--   e7  Adults are unchanged.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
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
  KEN_P constant uuid := 'a0000000-0000-0000-0000-000000000002';
  ROB   constant uuid := '44444444-4444-4444-4444-444444444444';
  ROB_P constant uuid := 'a0000000-0000-0000-0000-000000000003';
  elite uuid;
  ava uuid; eli uuid; fay uuid; cal uuid; dot uuid;
  mon date; starts timestamptz;
  e_def uuid; e_mem uuid; e_pub uuid; e_late uuid; adult uuid;
  n int; v text; r public.registrations;
begin
  mon := current_date + ((8 - extract(isodow from current_date)::int) % 7) + 7;
  starts := (mon + time '16:00') at time zone 'America/New_York';
  select id into elite from public.junior_programs where name = 'Elite';

  insert into public.waivers (version, kind, title, organizer, body)
  values ('p2-elite', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p2-elite')
  on conflict (key) do update set value = excluded.value;

  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Elite', date '2012-01-01');
  select id into eli from public.add_my_child('Eli', 'Elite', date '2011-01-01');
  select id into fay from public.add_my_child('Fay', 'Elite', date '2013-01-01');
  perform public.accept_child_waiver(x, 'p2-elite', 'Maria Probe') from unnest(array[ava, eli, fay]) x;
  perform pg_temp.as_user(ROB);
  select id into cal from public.add_my_child('Cal', 'Elite', date '2012-02-02');
  select id into dot from public.add_my_child('Dot', 'Elite', date '2012-03-03');
  perform public.accept_child_waiver(x, 'p2-elite', 'Rob Probe') from unnest(array[cal, dot]) x;

  perform pg_temp.as_user(TARA);
  -- e1: no windows given, so the adult defaults.
  select id into e_def from public.admin_upsert_clinic(null, 'Elite Probe Default', 'juniors', starts, 90, 12,
      null, null, null, null, null);
  -- Members' window now, everyone tomorrow; cap 2.
  select id into e_mem from public.admin_upsert_clinic(null, 'Elite Probe Members', 'juniors', starts + interval '1 day', 90, 2,
      null, null, now() - interval '1 hour', now() + interval '1 day', null);
  -- After Friday noon; cap 1.
  select id into e_pub from public.admin_upsert_clinic(null, 'Elite Probe Public', 'juniors', starts + interval '2 days', 90, 1,
      null, null, now() - interval '2 days', now() - interval '1 hour', null);
  -- Starts in two hours, closed a minute ago: late requests only.
  select id into e_late from public.admin_upsert_clinic(null, 'Elite Probe Late', 'juniors', now() + interval '2 hours', 90, 12,
      null, null, now() - interval '2 days', now() - interval '1 day', now() - interval '1 minute');
  select id into adult from public.admin_upsert_clinic(null, 'Coed Probe Adult', 'coed', starts, 90, 12,
      null, null, now() - interval '2 days', now() - interval '1 day', null);
  perform public.admin_set_clinic_program(x, elite) from unnest(array[e_def, e_mem, e_pub, e_late]) x;
  perform public.admin_set_clinic_prices(x, 2500, 3000) from unnest(array[e_def, e_mem, e_pub, e_late]) x;
  perform pg_temp.as_user(null);
  update public.clinics set status = 'published' where id in (e_def, e_mem, e_pub, e_late, adult);
  perform pg_temp.as_user(TARA);

  -- ------------------------------------------------------------ e1
  select to_char(member_opens_at at time zone 'America/New_York', 'YYYY-MM-DD Dy HH24:MI') || ' / '
      || to_char(public_opens_at at time zone 'America/New_York', 'YYYY-MM-DD Dy HH24:MI')
    into v from public.clinics where id = e_def;
  insert into _probe_result values ('e1a_adult_windows_by_default',
    to_char(mon - 4, 'YYYY-MM-DD') || ' Thu 08:00 / ' || to_char(mon - 3, 'YYYY-MM-DD') || ' Fri 12:00', v);

  -- ------------------------------------------------------------ e2
  insert into _probe_result values ('e2a_adult_clinic_has_no_program', 'not_a_juniors_clinic',
    pg_temp.try(format('select public.admin_set_clinic_program(%L, %L)', adult, elite)));
  select coalesce(junior_program_id::text, 'none') into v from public.clinics where id = adult;
  insert into _probe_result values ('e2b_and_none_set', 'none', v);
  -- Put back by hand if the rule above was broken, so e7 still tests adults.
  perform pg_temp.as_user(null);
  update public.clinics set junior_program_id = null where id = adult and junior_program_id is not null;
  perform pg_temp.as_user(TARA);
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('e2c_parent_cannot_set', 'not_authorized',
    pg_temp.try(format('select public.admin_set_clinic_program(%L, null)', e_mem)));

  -- ------------------------------------------------------------ e3
  insert into _probe_result values ('e3a_unapproved_child_refused', 'program_approval_required',
    pg_temp.try(format('select public.register_for_clinic(%L, %L, null)', e_mem, ava)));
  select count(*) into n from public.registrations where player_id = ava;
  insert into _probe_result values ('e3b_and_no_row', '0', n::text);
  insert into _probe_result values ('e3c_unapproved_late_request_refused', 'program_approval_required',
    pg_temp.try(format('select public.request_late_spot(%L, %L, null)', e_late, ava)));
  select count(*) into n from public.late_requests where player_id = ava;
  insert into _probe_result values ('e3d_and_no_row', '0', n::text);
  perform pg_temp.try(format('select public.request_program_approval(%L, %L)', ava, elite));
  insert into _probe_result values ('e3e_requested_is_not_approved', 'program_approval_required',
    pg_temp.try(format('select public.register_for_clinic(%L, %L, null)', e_mem, ava)));
  perform pg_temp.as_user(TARA);
  perform public.admin_preapprove_program(x, elite) from unnest(array[ava, eli, fay, cal]) x;
  v := pg_temp.val(format('select status::text from public.place_player(%L, %L, ''in'')', e_pub, dot));
  insert into _probe_result values ('e3f_tara_places_an_unapproved_child', 'in', v);

  -- ------------------------------------------------------------ e4, e5
  perform pg_temp.as_user(MARIA);
  v := pg_temp.val(format('select r.status || ''/'' || r.price_cents_charged || ''/'' || r.was_member from public.register_for_clinic(%L, %L, null) r', e_mem, ava));
  insert into _probe_result values ('e4a_member_family_in_members_window', 'in/2500/true', v);
  v := pg_temp.val(format('select status::text from public.register_for_clinic(%L, %L, null)', e_mem, eli));
  insert into _probe_result values ('e4b_second_place', 'in', v);
  v := pg_temp.val(format('select status::text from public.register_for_clinic(%L, %L, null)', e_mem, fay));
  insert into _probe_result values ('e4c_full_is_the_waitlist', 'pool', v);
  perform pg_temp.as_user(ROB);
  insert into _probe_result values ('e4d_nonmember_family_waits_for_friday', 'registration_not_open',
    pg_temp.try(format('select public.register_for_clinic(%L, %L, null)', e_mem, cal)));
  select count(*) into n from public.registrations where player_id = cal;
  insert into _probe_result values ('e4e_and_no_row', '0', n::text);
  v := pg_temp.val(format('select r.status || ''/'' || r.price_cents_charged || ''/'' || r.was_member from public.register_for_clinic(%L, %L, null) r', e_pub, cal));
  insert into _probe_result values ('e4f_after_friday_noon_the_waitlist', 'pool/3000/false', v);
  perform pg_temp.as_user(MARIA);
  v := pg_temp.val(format('select status::text from public.register_for_clinic(%L, %L, null)', e_pub, ava));
  insert into _probe_result values ('e4g_members_too_after_friday_noon', 'pool', v);

  perform pg_temp.as_user(TARA);
  perform public.admin_set_membership(ROB_P, true);
  select p.is_member || '/' || g.was_member || '/' || g.price_cents_charged into v
    from public.players p, public.registrations g where p.id = cal and g.player_id = cal and g.clinic_id = e_pub;
  insert into _probe_result values ('e5a_family_membership_follows_unpaid', 'true/true/2500', v);
  perform public.admin_set_membership(cal, false);
  select is_member::text into v from public.players where id = cal;
  insert into _probe_result values ('e5b_child_follows_family_not_tara', 'true', v);
  perform public.admin_set_membership(ROB_P, false);
  select p.is_member || '/' || g.price_cents_charged into v
    from public.players p, public.registrations g where p.id = cal and g.player_id = cal and g.clinic_id = e_pub;
  insert into _probe_result values ('e5c_and_back', 'false/3000', v);
  update public.players set is_active = false where id = KEN_P;   -- Tara's Active switch on an adult
  perform pg_temp.as_user(KEN);
  select id into dot from public.add_my_child('Kit', 'Elite', date '2014-01-01');
  select is_member::text into v from public.players where id = dot;
  insert into _probe_result values ('e5d_inactive_adult_member_is_no_family_member', 'false', v);
  perform pg_temp.as_user(TARA);
  update public.players set is_active = true where id = KEN_P;
  select is_member::text into v from public.players where id = dot;
  insert into _probe_result values ('e5e_reactivated_family_member_again', 'true', v);

  -- ------------------------------------------------------------ e6
  perform pg_temp.as_user(MARIA);
  select count(*) into n from public.clinics_public where id in (e_def, e_mem, e_pub, e_late);
  insert into _probe_result values ('e6a_old_apps_see_no_elite_day', '0', n::text);
  select count(*) into n from public.my_registrations where player_id in (ava, eli, fay);
  insert into _probe_result values ('e6b_old_apps_see_no_childs_registration', '0', n::text);
  select x.price_cents || '/' || (x.opens_at = c.member_opens_at) || '/' || coalesce(x.registration_status, 'none')
         || '/' || x.approval_status
    into v from public.junior_clinics_for_child(ava) x join public.clinics c on c.id = x.clinic_id
   where x.clinic_id = e_mem;
  insert into _probe_result values ('e6c_new_read_member_child', '2500/true/in/approved', v);
  select count(*) into n from public.junior_clinics_for_child(ava) x where x.clinic_id = adult;
  insert into _probe_result values ('e6d_no_adult_clinic_in_it', '0', n::text);
  perform pg_temp.as_user(ROB);
  select x.price_cents || '/' || (x.opens_at = c.public_opens_at) || '/' || coalesce(x.registration_status, 'none')
    into v from public.junior_clinics_for_child(cal) x join public.clinics c on c.id = x.clinic_id
   where x.clinic_id = e_mem;
  insert into _probe_result values ('e6e_new_read_nonmember_child', '3000/true/none', v);
  insert into _probe_result values ('e6f_not_your_child', 'not_your_child',
    pg_temp.try(format('select public.junior_clinics_for_child(%L)', ava)));

  -- ------------------------------------------------------------ e7
  perform pg_temp.as_user(KEN);
  v := pg_temp.val(format('select status::text from public.register_for_clinic(%L, %L, null)', adult, KEN_P));
  insert into _probe_result values ('e7a_adult_registers_as_before', 'pool', v);
  insert into _probe_result values ('e7b_adult_not_on_elite_day', 'wrong_player_kind',
    pg_temp.try(format('select public.register_for_clinic(%L, %L, null)', e_mem, KEN_P)));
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
