-- elite_copy_week.sql
--
-- Copy to next week keeps an Elite day an Elite day (20261209000001,
-- launch checklist J8). Rule, from decision 0063 §5 and 0027 §2:
--
--   c1  A juniors clinic tied to a program is copied tied to the same program.
--   c2  Its two prices are the ones Tara set, not the adult table's.
--   c3  An adult clinic is copied as before: no program, prices from the
--       length (60 minutes: member $18, non-member $23; decision 0002,
--       20261107000001).
--   c4  A parent (Maria, a member) sees the copied Elite day for their child,
--       at the member price, once Tara
--       publishes it.
--
-- Source week Sunday 2027-02-07 (no daylight-saving change near it); the
-- Elite day is Tuesday 2027-02-09 16:00 New York, 90 minutes, Tara's price
-- member $25.00, non-member $30.00. Its copy, by hand: Tuesday 2027-02-16
-- 16:00 New York = 21:00 UTC (EST, UTC-5).
begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;
create function pg_temp.as_user(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', case when u is null then '' else json_build_object('sub', u)::text end, true);
$f$;

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  elite uuid; e_src uuid; a_src uuid; e_copy public.clinics; a_copy public.clinics;
  ava uuid; n int;
begin
  select id into elite from public.junior_programs where name = 'Elite';
  insert into public.waivers (version, kind, title, organizer, body)
  values ('p-elite-copy', 'junior', 'Probe Parent Waiver', 'Probe', 'probe');
  insert into public.app_settings (key, value) values ('junior_waiver_version', 'p-elite-copy')
  on conflict (key) do update set value = excluded.value;

  perform pg_temp.as_user(TARA);
  select id into e_src from public.admin_upsert_clinic(null, 'Elite Tuesday', 'juniors',
    '2027-02-09 21:00+00', 90, 12, null, null, null, null, null);
  perform public.admin_set_clinic_program(e_src, elite);
  perform public.admin_set_clinic_prices(e_src, 2500, 3000);
  select id into a_src from public.admin_upsert_clinic(null, 'Probe Coed Copy', 'coed',
    '2027-02-10 14:00+00', 60, 8, null, null, null, null, null);
  perform public.admin_set_clinic_prices(a_src, 1000, 1100);

  perform public.admin_copy_week(date '2027-02-07');

  select * into e_copy from public.clinics
   where name = 'Elite Tuesday' and starts_at = timestamptz '2027-02-16 21:00+00';
  select * into a_copy from public.clinics
   where name = 'Probe Coed Copy' and starts_at = timestamptz '2027-02-17 14:00+00';

  insert into _probe_result values
    ('c1_elite_copy_exists', 'true', (e_copy.id is not null)::text),
    ('c1_elite_copy_keeps_program', 'true', (e_copy.junior_program_id is not distinct from elite)::text),
    ('c1_elite_copy_is_juniors', 'juniors', e_copy.audience::text),
    ('c2_elite_copy_member_price', '2500', e_copy.member_price_cents::text),
    ('c2_elite_copy_nonmember_price', '3000', e_copy.nonmember_price_cents::text),
    ('c3_adult_copy_no_program', 'true', (a_copy.id is not null and a_copy.junior_program_id is null)::text),
    ('c3_adult_copy_member_price_from_table', '1800', a_copy.member_price_cents::text),
    ('c3_adult_copy_nonmember_price_from_table', '2300', a_copy.nonmember_price_cents::text);

  perform public.publish_clinic(e_copy.id);
  perform pg_temp.as_user(MARIA);
  select id into ava from public.add_my_child('Ava', 'Copy', date '2012-01-01');
  perform public.accept_child_waiver(ava, 'p-elite-copy', 'Maria Probe');
  select count(*) into n from public.junior_clinics_for_child(ava) j where j.clinic_id = e_copy.id;
  insert into _probe_result values ('c4_parent_sees_copied_elite_day', '1', n::text);
  select count(*) into n from public.junior_clinics_for_child(ava) j
   where j.clinic_id = e_copy.id and j.price_cents = 2500;
  insert into _probe_result values ('c4_parent_sees_tara_member_price', '1', n::text);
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
