-- elite_copy_week.sql
--
-- Copy to next week keeps an Elite day an Elite day, and a private one stays
-- private (20261209000001, launch checklist J8). Rule, from decision 0063 §5,
-- 0027 §2 and 0062:
--
--   c1  A juniors clinic tied to a program is copied tied to the same program.
--   c2  Its two prices are the ones Tara set, not the adult table's; rain
--       half-price is not carried (the copy is full price, rain off).
--   c3  An adult clinic is copied as before: no program, prices from the
--       length (60 minutes: member $18, non-member $23; decision 0002,
--       20261107000001). So is a juniors clinic tied to no program (90
--       minutes: $22 / $28).
--   c4  A parent (Maria, a member) sees the copied Elite day for their child,
--       at the member price, once Tara publishes it.
--   c5  A private Elite day (0062) is listed only to a child Tara put on it.
--   c6  Changing an Elite day's length keeps Tara's prices; an adult clinic's
--       length change still takes the table's (60 to 90 minutes: $22 / $28).
--
-- Dates far ahead so the probe never ages out: source week Sunday 2099-02-08
-- (EST, no daylight-saving change near it). Elite Tuesday 2099-02-10 16:00 New
-- York = 21:00 UTC, 90 minutes, Tara's price member $25.00, non-member
-- $30.00, rain on; its copy, by hand, Tuesday 2099-02-17 21:00 UTC.
begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  elite uuid; e_src uuid; a_src uuid; j_src uuid;
  e_copy public.clinics; a_copy public.clinics; j_copy public.clinics;
  ava uuid; n int;
begin
  select id into elite from public.junior_programs where name = 'Elite';
  insert into _probe_result values ('c0_elite_program_exists', 'true', (elite is not null)::text);
  insert into public.waivers (version, kind, title, organizer, body)
  values ('p-elite-copy', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p-elite-copy')
  on conflict (key) do update set value = excluded.value;

  perform pg_temp.as_user(TARA);
  select id into e_src from public.admin_upsert_clinic(null, 'Elite Tuesday', 'juniors',
    '2099-02-10 21:00+00', 90, 12, null, null, null, null, null);
  perform public.admin_set_clinic_program(e_src, elite);
  perform public.admin_set_clinic_prices(e_src, 2500, 3000);
  perform public.admin_set_rain_half(e_src, true);
  select id into a_src from public.admin_upsert_clinic(null, 'Probe Coed Copy', 'coed',
    '2099-02-11 14:00+00', 60, 8, null, null, null, null, null);
  perform public.admin_set_clinic_prices(a_src, 1000, 1100);
  select id into j_src from public.admin_upsert_clinic(null, 'Probe Juniors No Program', 'juniors',
    '2099-02-11 21:00+00', 90, 8, null, null, null, null, null);
  perform public.admin_set_clinic_prices(j_src, 900, 950);

  perform public.admin_copy_week(date '2099-02-08');

  select * into e_copy from public.clinics where name = 'Elite Tuesday' and starts_at = timestamptz '2099-02-17 21:00+00';
  select * into a_copy from public.clinics where name = 'Probe Coed Copy' and starts_at = timestamptz '2099-02-18 14:00+00';
  select * into j_copy from public.clinics where name = 'Probe Juniors No Program' and starts_at = timestamptz '2099-02-18 21:00+00';

  insert into _probe_result values
    ('c1_elite_copy_exists', 'true', (e_copy.id is not null)::text),
    ('c1_elite_copy_keeps_program', 'true', coalesce((e_copy.junior_program_id = elite)::text, 'null')),
    ('c1_elite_copy_is_juniors', 'juniors', e_copy.audience::text),
    ('c2_elite_copy_member_price', '2500', e_copy.member_price_cents::text),
    ('c2_elite_copy_nonmember_price', '3000', e_copy.nonmember_price_cents::text),
    ('c2_elite_copy_rain_off', 'false', e_copy.rain_half::text),
    ('c3_adult_copy_no_program', 'true', (a_copy.id is not null and a_copy.junior_program_id is null)::text),
    ('c3_adult_copy_member_price_from_table', '1800', a_copy.member_price_cents::text),
    ('c3_adult_copy_nonmember_price_from_table', '2300', a_copy.nonmember_price_cents::text),
    ('c3_juniors_no_program_member_price_from_table', '2200', j_copy.member_price_cents::text),
    ('c3_juniors_no_program_nonmember_price_from_table', '2800', j_copy.nonmember_price_cents::text);

  perform public.publish_clinic(e_copy.id);
  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Copy', (current_date - interval '13 years')::date);
  perform public.accept_child_waiver(ava, 'p-elite-copy', 'Maria Probe');
  select count(*) into n from public.junior_clinics_for_child(ava) j where j.clinic_id = e_copy.id;
  insert into _probe_result values ('c4_parent_sees_copied_elite_day', '1', n::text);
  select count(*) into n from public.junior_clinics_for_child(ava) j
   where j.clinic_id = e_copy.id and j.price_cents = 2500;
  insert into _probe_result values ('c4_parent_sees_tara_member_price', '1', n::text);

  perform pg_temp.as_user(TARA);
  perform public.admin_set_clinic_private(e_copy.id, true);
  perform pg_temp.as_user(MARIA);
  select count(*) into n from public.junior_clinics_for_child(ava) j where j.clinic_id = e_copy.id;
  insert into _probe_result values ('c5_private_elite_day_hidden_from_child_not_on_it', '0', n::text);
  perform pg_temp.as_user(TARA);
  perform public.place_player(e_copy.id, ava, 'in');
  perform pg_temp.as_user(MARIA);
  select count(*) into n from public.junior_clinics_for_child(ava) j where j.clinic_id = e_copy.id;
  insert into _probe_result values ('c5_private_elite_day_listed_to_child_tara_put_on', '1', n::text);

  perform pg_temp.as_user(TARA);
  perform public.admin_set_rain_half(e_src, false);   -- a length change waits for rain off (0053)
  perform public.admin_upsert_clinic(e_src, null, null, null, 120, null, null, null, null, null, null);
  perform public.admin_upsert_clinic(a_src, null, null, null, 90, null, null, null, null, null, null);
  insert into _probe_result
  select 'c6_elite_length_change_keeps_member_price', '2500', member_price_cents::text from public.clinics where id = e_src
  union all
  select 'c6_elite_length_change_keeps_nonmember_price', '3000', nonmember_price_cents::text from public.clinics where id = e_src
  union all
  select 'c6_adult_length_change_takes_table_member', '2200', member_price_cents::text from public.clinics where id = a_src
  union all
  select 'c6_adult_length_change_takes_table_nonmember', '2800', nonmember_price_cents::text from public.clinics where id = a_src;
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
