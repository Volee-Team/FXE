-- junior_waiver_text.sql
--
-- Tara's junior waiver, 20261203000005 (decision 0061). Her text of
-- 2026-12-02 (FXE_Junior_Tennis_and_Summer_Camp_Waiver.pdf, page 1) with the
-- Coverage period line and "during the coverage period" removed (Tara and
-- John). Pinned character for character: a corrected text is not the text
-- she sent, and a signature records which version it signed.
--
-- The seed removes junior_waiver_version locally, so the juniors probes start
-- from no text; that the migration made it current is checked on hosted after
-- the push (read-only), the one place it is meant to hold.
--
-- Expected: every row reads PASS.

begin;
create temporary table _probe_result (check_name text, expected text, actual text) on commit drop;

do $$
declare
  w public.waivers;
  expected_body constant text := $w$Permission to participate

I am the parent or legal guardian of the child named above and have authority to give this permission. I give my child permission to participate in FXE junior tennis and summer camp activities for which my child is registered. These may include junior sessions, approved drop-ins, drills, games, and scheduled make-up classes at Foxcroft East Racquet & Swim Club.

Acknowledgment of risk

I understand that tennis and outdoor camp activities involve risks. My child could be hit by a ball or racquet, collide with another participant, trip or fall, or experience heat illness, dehydration, or an allergic reaction. Injuries can be serious. I understand these risks and voluntarily allow my child to participate.

I agree to keep my child’s emergency contact, allergy, and relevant medical information current and to tell FXE staff about any health restrictions or care instructions they need to know before my child participates.

Emergency care

If my child is injured or becomes ill, I authorize FXE staff to provide first aid within their training, call emergency medical services, and arrange emergency transport if needed. I authorize staff to share relevant health information with emergency responders. Staff may take these steps immediately and will make reasonable efforts to contact me or my designated emergency contact as soon as practicable.

Parent or guardian release

To the extent permitted by North Carolina law, I release FXE Tennis, LLC, Foxcroft East Racquet & Swim Club, and their coaches, employees, and agents acting in their program roles from claims that I personally have arising from my child’s participation and resulting from the inherent risks described above. My child retains their own legal rights and claims.$w$;
begin
  select * into w from public.waivers where version = 'junior-2026-12';
  insert into _probe_result values ('her_text_is_a_junior_waiver', 'junior', coalesce(w.kind, 'NONE'));
  insert into _probe_result values ('title', 'FXE Junior Tennis & Summer Camp: Parent or Guardian Consent, Acknowledgment of Risk, and Release', coalesce(w.title, 'NONE'));
  insert into _probe_result values ('organizer', 'FXE Tennis, LLC and Foxcroft East Racquet & Swim Club', coalesce(w.organizer, 'NONE'));
  insert into _probe_result values ('body_character_for_character', md5(expected_body), coalesce(md5(w.body), 'NONE'));
  insert into _probe_result values ('no_coverage_period', 'false', (w.body ilike '%coverage period%')::text);
  insert into _probe_result values ('her_apostrophes_kept', '2', (length(w.body) - length(replace(w.body, '’', '')))::text);
end $$;

select check_name,
       case when expected = actual then 'PASS' else 'FAIL' end as result,
       expected, actual
  from _probe_result;
rollback;
