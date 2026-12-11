-- juniors_order_notes_ratings.sql
--
-- Decision 0066 (20261207000002). Written from Tara's words, not the code:
--
--   o  "Should go Red, Orange, Rec, Junior elite, Elite. In that order":
--      the programs as she has them live (one per weekday, her own order
--      numbers drifted: Red Dot 15, Orange Dot 30, Elite 15), listed in her
--      order, weekdays Sunday first within each, camps after.
--   n  "have a box for parent to write message - about the child's
--      background": the note goes with the request and only Tara reads it;
--      the old two-argument call still works; deleting the account clears it.
--   p  "allow pros to see usta ratings on everyone": a pro's today and week
--      carry each adult's rating.
--
-- Every expected value is the literal answer of the rule; lists in brackets.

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

-- ------------------------------------------------------------------ o1
insert into _probe_result values
  ('o1a_red',     '1', pg_temp.val($q$select public.junior_program_rank('Red Dot Mondays')::text$q$)),
  ('o1b_orange',  '2', pg_temp.val($q$select public.junior_program_rank('Orange Dot Tuesdays')::text$q$)),
  ('o1c_rec',     '3', pg_temp.val($q$select public.junior_program_rank('Recreational Yellow Thursdays')::text$q$)),
  ('o1d_jr_elite','4', pg_temp.val($q$select public.junior_program_rank('Junior Elite Wednesdays')::text$q$)),
  ('o1e_elite',   '5', pg_temp.val($q$select public.junior_program_rank('Elite Mondays')::text$q$)),
  ('o1f_camp',    '6', pg_temp.val($q$select public.junior_program_rank('Winter Break - Mini Tennis Camp (Monday)')::text$q$)),
  ('o1g_fred_is_not_red', '6', pg_temp.val($q$select public.junior_program_rank('Fred''s Group')::text$q$)),
  ('o1h_tuesday', '3', pg_temp.val($q$select public.junior_program_day('Orange Dot Tuesdays')::text$q$)),
  ('o1i_thursday','5', pg_temp.val($q$select public.junior_program_day('Orange Dot Thursdays')::text$q$)),
  ('o1j_no_day',  '8', pg_temp.val($q$select public.junior_program_day('Junior Elite')::text$q$));

do $$
declare
  TARA  constant uuid := '11111111-1111-1111-1111-111111111111';
  MARIA constant uuid := '22222222-2222-2222-2222-222222222222';
  CASEY constant uuid := '77777777-7777-7777-7777-777777777777';   -- the seeded pro
  ny date := (now() at time zone 'America/New_York')::date;
  kid uuid; jem uuid; elm uuid; v text; n int; m_player uuid; m_before boolean;
begin
  -- Her programs as they are live (names, ages, approval, her order numbers).
  update public.junior_programs set active = false;
  insert into public.junior_programs (name, age_guidance, needs_approval, sort_order) values
    ('Elite Mondays', 'Level Based', true, 15), ('Elite Wednesdays', 'Level Based', true, 15),
    ('Recreational Yellow Thursdays', 'Ages 10+', false, 15), ('Recreational Yellow Tuesdays', 'Ages 10+', false, 15),
    ('Red Dot Mondays', 'Ages 3-6', false, 15), ('Red Dot Wednesdays', 'Ages 3-6', false, 15),
    ('Junior Elite Mondays', 'Level Based', true, 20), ('Junior Elite Wednesdays', 'Level Based', true, 20),
    ('Orange Dot Thursdays', 'Ages 6-10', false, 30), ('Orange Dot Tuesdays', 'Ages 6-10', false, 30),
    ('Winter Break - Mini Tennis Camp (Tuesday)', 'Ages 6-12', false, 30),
    ('Winter Break - Mini Tennis Camp (Monday)', 'Junior Elite/Elite', true, 30);
  select id into jem from public.junior_programs where name = 'Junior Elite Mondays';
  select id into elm from public.junior_programs where name = 'Elite Mondays';

  -- ------------------------------------------------------------ o2, o3
  perform pg_temp.as_user(MARIA);
  select string_agg(p.name, ',' order by o) into v from public.list_junior_programs() with ordinality p(id, name, d, a, na, so, o);
  insert into _probe_result values ('o2_list_in_her_order',
    '[Red Dot Mondays,Red Dot Wednesdays,Orange Dot Tuesdays,Orange Dot Thursdays,Recreational Yellow Tuesdays,Recreational Yellow Thursdays,Junior Elite Mondays,Junior Elite Wednesdays,Elite Mondays,Elite Wednesdays,Winter Break - Mini Tennis Camp (Monday),Winter Break - Mini Tennis Camp (Tuesday)]',
    '[' || coalesce(v, '') || ']');
  -- A 10-year-old: no Red Dot (Ages 3-6), the rest in the same order.
  select id into kid from public.add_my_child('Order', 'Probe', (ny - interval '10 years')::date);
  select string_agg(p.name, ',' order by o) into v from public.junior_programs_for_child(kid) with ordinality p(id, name, d, a, na, so, o);
  insert into _probe_result values ('o3_child_list_in_her_order',
    '[Orange Dot Tuesdays,Orange Dot Thursdays,Recreational Yellow Tuesdays,Recreational Yellow Thursdays,Junior Elite Mondays,Junior Elite Wednesdays,Elite Mondays,Elite Wednesdays,Winter Break - Mini Tennis Camp (Monday),Winter Break - Mini Tennis Camp (Tuesday)]',
    '[' || coalesce(v, '') || ']');

  -- ------------------------------------------------------------ n
  -- The old app's call: two arguments, no note.
  insert into _probe_result values ('n1_two_argument_call_works', 'ok',
    pg_temp.try(format('select public.request_program_approval(%L, %L)', kid, jem)));
  -- Asking again with a note adds it to the request still waiting.
  perform public.request_program_approval(kid, jem, '  Plays USTA L6, high school JV.  ');
  -- A note on Elite, then whitespace only on a second tap: the note stays.
  perform public.request_program_approval(kid, elm, 'Ranked in district.');
  perform public.request_program_approval(kid, elm, '   ');
  insert into _probe_result values ('n2_too_long_refused', 'note_too_long',
    pg_temp.try(format('select public.request_program_approval(%L, %L, %L)', kid, elm, repeat('x', 1001))));
  -- The parent's own read carries no note.
  select coalesce(string_agg(a, ','), '') into v
    from unnest((select proargnames from pg_proc where oid = 'public.my_program_approvals()'::regprocedure)) a
   where a ilike '%note%';
  insert into _probe_result values ('n3_parent_read_has_no_note', '', v);
  perform pg_temp.as_user(CASEY);
  insert into _probe_result values ('n4_pro_cannot_read_requests', 'not_authorized',
    pg_temp.try('select * from public.admin_program_approvals()'));
  perform pg_temp.as_user(TARA);
  select string_agg(a.program_name || '=' || coalesce(a.request_note, '-'), ',' order by a.program_name) into v
    from public.admin_program_approvals() a where a.player_id = kid;
  insert into _probe_result values ('n5_tara_reads_the_notes',
    '[Elite Mondays=Ranked in district.,Junior Elite Mondays=Plays USTA L6, high school JV.]', '[' || coalesce(v, '') || ']');
  -- Once she has decided, a parent's later note changes nothing.
  perform public.admin_decide_program_approval(kid, jem, true);
  perform pg_temp.as_user(MARIA);
  perform public.request_program_approval(kid, jem, 'Changed my mind.');
  select request_note into v from public.program_approvals where player_id = kid and program_id = jem;
  insert into _probe_result values ('n6_decided_keeps_its_note', 'Plays USTA L6, high school JV.', coalesce(v, '-'));
  -- Deleting the account clears the notes.
  perform pg_temp.as_user(null);
  update public.accounts set deleted_at = now() where id = MARIA;
  select count(*) into n from public.program_approvals where player_id = kid and request_note is not null;
  insert into _probe_result values ('n7_deleted_account_clears_notes', '0', n::text);
  update public.accounts set deleted_at = null where id = MARIA;

  -- ------------------------------------------------------------ p
  -- Every adult on a pro's week carries their rating, as stored.
  perform pg_temp.as_user(CASEY);
  select count(*) into n from public.pro_week() w
    join public.registrations r on r.id = w.registration_id
    join public.players p on p.id = r.player_id
   where w.adult_rating is distinct from p.adult_rating;
  insert into _probe_result values ('p1_week_ratings_match', '0', n::text);
  select count(*) into n from public.pro_week() w where w.registration_id is not null and w.adult_rating is not null;
  insert into _probe_result values ('p2_week_has_ratings', 'true', (n > 0)::text);
  select count(*) into n from public.pro_today() w
    join public.registrations r on r.id = w.registration_id
    join public.players p on p.id = r.player_id
   where w.adult_rating is distinct from p.adult_rating;
  insert into _probe_result values ('p3_today_ratings_match', '0', n::text);
  select count(*) into n from public.pro_today() w where w.registration_id is not null and w.adult_rating is not null;
  insert into _probe_result values ('p4_today_has_ratings', 'true', (n > 0)::text);

  -- m. Tara, 2026-12-10: "Pros should see if players are members or
  --    nonmembers (along with rating)" (20261210000004): each adult on a
  --    pro's week and today carries their member status as it is now.
  select count(*) into n from public.pro_week() w
    join public.registrations r on r.id = w.registration_id
    join public.players p on p.id = r.player_id
   where w.is_member is distinct from p.is_member;
  insert into _probe_result values ('m1_week_membership_matches', '0', n::text);
  select count(*) into n from public.pro_today() w
    join public.registrations r on r.id = w.registration_id
    join public.players p on p.id = r.player_id
   where w.is_member is distinct from p.is_member;
  insert into _probe_result values ('m2_today_membership_matches', '0', n::text);
  select count(*) into n from public.pro_week() w where w.registration_id is not null and w.is_member is null;
  insert into _probe_result values ('m3_every_adult_says_one_or_the_other', '0', n::text);
  -- Tara changes one of them; the pro's next read says so.
  select r.player_id, p.is_member into m_player, m_before from public.pro_week() w
    join public.registrations r on r.id = w.registration_id
    join public.players p on p.id = r.player_id
   order by r.id limit 1;
  perform pg_temp.as_user(null);
  update public.players set is_member = not m_before where id = m_player;
  perform pg_temp.as_user(CASEY);
  select string_agg(distinct w.is_member::text, ',') into v from public.pro_week() w
    join public.registrations r on r.id = w.registration_id where r.player_id = m_player;
  insert into _probe_result values ('m4_pro_sees_taras_change', (not m_before)::text, coalesce(v, '-'));
  -- The same on today's list (the sql-auditor): someone on today's.
  select r.player_id, p.is_member into m_player, m_before from public.pro_today() w
    join public.registrations r on r.id = w.registration_id
    join public.players p on p.id = r.player_id
   order by r.id limit 1;
  insert into _probe_result values ('m5a_someone_is_on_today', 'true', (m_player is not null)::text);
  perform pg_temp.as_user(null);
  update public.players set is_member = not m_before where id = m_player;
  perform pg_temp.as_user(CASEY);
  select string_agg(distinct w.is_member::text, ',') into v from public.pro_today() w
    join public.registrations r on r.id = w.registration_id where r.player_id = m_player;
  insert into _probe_result values ('m5_today_follows_too', (not m_before)::text, coalesce(v, '-'));
  perform pg_temp.as_user(MARIA);
  insert into _probe_result values ('p5_player_cannot_read_pro_week', 'not_authorized',
    pg_temp.try('select * from public.pro_week()'));
  perform pg_temp.as_user(null);
end;
$$;

select check_name, expected, actual,
  case
    when actual = expected then 'PASS'
    when expected ~ '[A-Za-z]' and strpos(actual, expected) > 0 then 'PASS'
    else 'FAIL'
  end as result
from _probe_result
order by check_name;

rollback;
