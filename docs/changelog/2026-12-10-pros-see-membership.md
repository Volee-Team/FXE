# 2026-12-10: pros see member or non-member beside the rating

Tara, item 1 of her "New update for app" text: "Pros should see if players
are members or nonmembers (along with rating)."

- `20261210000004_pros_see_membership.sql`: `pro_week` and `pro_today` gain
  `is_member`, the player's status now (`players.is_member`, Tara's to set),
  not `registrations.was_member`, the price snapshot. Dropped and created
  again (a RETURNS TABLE cannot change in place), then revoked from public and
  anon and granted to authenticated.
- The app: "Member" or "Non-member" after the rating on each player of the
  pro's Today and week (`ProToday.memberLine`); an older server shows neither.
  Pros get it with 1.1.2.
- Tests: `juniors_order_notes_ratings` m1 to m4 (each row matches the player;
  every adult says one or the other; Tara flips one and the pro's next read
  follows), `pro_role` r2 (the exact column list), `ProTodayTests` (17 of 17),
  `ProFlowUITests` (the seed's Lena Member, Theo Non-member). Red runs, one
  break each: the sign-up snapshot instead of the status (m4 red: in the
  fixture the two agree, which is why m4 exists), a constant true (m1, m2
  red), and the app dropping the field (the unit test red).
