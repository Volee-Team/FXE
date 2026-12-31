# 2026-12-31: nobody signs up as an admin

Toward another club (decision 0074). The database made one typed-in email,
Tara's, an admin wherever these migrations ran (Alex's find), so another club's
copy would have made Tara its admin. It also never expired: had she deleted her
account, the next person to type that address would have been an admin.

- The first fix read the email from a setting that worked once. The security
  review broke it: sign-up does not prove an address (decision 0011) and a
  coach's is public, so a stranger could sign up with it first and wait.
- So `20261231000001` removes the promotion altogether. A new club's coach signs
  up, says they are in, and is made an admin by account id (`clubs/README.md`).
- FXE's accounts do not change. If Tara or John ever deletes theirs and signs up
  again, they come back as a member until that step is done.
- `tests/sql/first_admin.sql` signs up through `create_my_account`, as the app
  does, and runs the coach's step.
- `docs/backlog.md`: the likely cause of the lost tap on Manage.
