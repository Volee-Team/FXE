# 2026-12-31: the first admin comes from a setting

Step 2 of 4 toward another club (decision 0074), its first piece. The database
made one typed-in email, Tara's, an admin wherever these migrations ran (Alex's
find), so another club's copy would have made Tara its admin and its own coach a
member. It also never expired: had she deleted her account, the next person to
sign up with that address would have been an admin.

- `20261231000001`: the email comes from `admin_settings.first_admin_email`,
  which no client can read or write, and is deleted when used. No setting, no
  promotion. Nothing changes for the accounts FXE has.
- `tests/sql/first_admin.sql`, 16 checks: four fail on the old function, none on
  the new (a throwaway Postgres 14; the full suite runs on GitHub).
- If Tara or John ever deletes their account and signs up again, put their email
  in the setting first, or they come back as a member.
- `docs/backlog.md`: the likely cause of the lost tap on Manage.
