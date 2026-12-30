# 2026-12-28

**Three hard rules get a test that tries to break them.** Conditional updates,
archive never delete, and a template that is copied in had been rules since August
and tests only by accident. `tests/sql/hard_rules.sql` sends every late answer at a
spot that was taken back, accepted or canceled; cancels a clinic, deactivates a
player and deletes an account and counts what is missing; and edits, archives and
deletes a template under a published clinic. **Nothing was broken.**

The part that lasts is the sweep: it reads every function's text and keeps two
lists, which function may delete from which table, and which sets a status without
naming the old one (one does, `accounts_deleted_cancel_junior`, and it locks the
rows it picked by status in the same statement). A new function that breaks a rule
is red the day it is written.

Seen red on a throwaway copy, one break at a time: `leave_pool` and
`cancel_registration` without their status, a new function that deletes and one
that sets a status blindly, a trigger that carries a template's edit to its
clinics, and one that deletes a canceled clinic's people.

What the sweep cannot see: SQL put together as text and run (`execute`), a foreign
key's cascade, and the edge functions, which hold the service key.
