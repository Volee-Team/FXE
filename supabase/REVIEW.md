# What a review of the database and edge functions looks for

Adds to the root `REVIEW.md`. Each line below was a real hole here once.

- **A new table or view with no `revoke all ... from anon, authenticated`
  before its grants.** Supabase gives both roles every privilege on creation,
  so `grant select` alone leaves INSERT, UPDATE, DELETE and TRUNCATE (rule 11,
  2026-08-13).
- **A new function without `revoke ... from public, anon`.** Revoking from
  `anon` alone does nothing while PUBLIC holds EXECUTE (rule 11, 2026-09-01).
- **A SECURITY DEFINER function** without `set search_path`, without
  `require_admin()` or an owner check before it acts, or that returns a count,
  a location, a court or another player's name to a player.
- **A client role gaining SELECT** on `clinics`, `registrations`,
  `player_notes` or `clinic_templates` (rule 1).
- **A column that grants a privilege** (`accounts.role`, `players.account_id`,
  `players.is_member`, or a new one like them) writable by the person it
  favours. It needs all three: column grants, `with check`, a trigger (rule 8).
- **`security_invoker` on a view.** It looks like the fix and breaks the app:
  these views must read as their owner (rule 11).
- **Capacity counted without the clinic row locked `for update`**, or a cap
  added to `place_player`.
- **A new boundary with no test that tries to cross it** and checks the
  resulting row, not only the error (rule 9).
- **An edited old migration**, a stored age, or `date_trunc('week', ...)`.
- **An edge function** that trusts an amount, a player or a role sent by the
  caller, answers a webhook before checking its signature, or logs a token,
  a card detail or an email address.

Accepted, not a finding: Supabase's `security_definer_view` lint.
