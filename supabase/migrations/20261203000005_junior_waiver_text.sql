-- 20261203000005_junior_waiver_text.sql
--
-- Tara's junior waiver (decision 0061: a waivers row of kind junior, made
-- current by app_settings.junior_waiver_version). Her text, sent 2026-12-02
-- as FXE_Junior_Tennis_and_Summer_Camp_Waiver.pdf, page 1, as written,
-- with two changes:
--   * the "Coverage period [Start date - end date]" line removed (Tara:
--     "Can take out the second line of ... Coverage period I mean");
--   * so the first paragraph's "during the coverage period" is removed too
--     (John, 2026-12-02: "yes").
-- The "Participant [Child's full name]" line is the app's: the screens show
-- the child's name. The "Electronic signature" sentence is the screens'
-- checkbox (John, 2026-12-02: "yes"). Page 2 is notes for us, not waiver
-- text. Her draft is marked "Draft for review" and recommends a North
-- Carolina attorney review the release; John is asking Tara. A revised text
-- is a new version (each signature records the version it signed).
--
-- Local and CI: supabase/seed.sql removes junior_waiver_version after the
-- migrations, so the probes keep starting from "no junior text yet" and
-- publish their own. tests/sql/junior_waiver_text.sql pins this text.

insert into public.waivers (version, kind, title, organizer, body) values (
  'junior-2026-12',
  'junior',
  'FXE Junior Tennis & Summer Camp: Parent or Guardian Consent, Acknowledgment of Risk, and Release',
  'FXE Tennis, LLC and Foxcroft East Racquet & Swim Club',
  $w$Permission to participate

I am the parent or legal guardian of the child named above and have authority to give this permission. I give my child permission to participate in FXE junior tennis and summer camp activities for which my child is registered. These may include junior sessions, approved drop-ins, drills, games, and scheduled make-up classes at Foxcroft East Racquet & Swim Club.

Acknowledgment of risk

I understand that tennis and outdoor camp activities involve risks. My child could be hit by a ball or racquet, collide with another participant, trip or fall, or experience heat illness, dehydration, or an allergic reaction. Injuries can be serious. I understand these risks and voluntarily allow my child to participate.

I agree to keep my child’s emergency contact, allergy, and relevant medical information current and to tell FXE staff about any health restrictions or care instructions they need to know before my child participates.

Emergency care

If my child is injured or becomes ill, I authorize FXE staff to provide first aid within their training, call emergency medical services, and arrange emergency transport if needed. I authorize staff to share relevant health information with emergency responders. Staff may take these steps immediately and will make reasonable efforts to contact me or my designated emergency contact as soon as practicable.

Parent or guardian release

To the extent permitted by North Carolina law, I release FXE Tennis, LLC, Foxcroft East Racquet & Swim Club, and their coaches, employees, and agents acting in their program roles from claims that I personally have arising from my child’s participation and resulting from the inherent risks described above. My child retains their own legal rights and claims.$w$
);

insert into public.app_settings (key, value) values ('junior_waiver_version', 'junior-2026-12')
on conflict (key) do update set value = excluded.value;
