---
paths:
  - "**/supabase/**"
  - "**/tests/sql/**"
---

# Database rules, with what each one cost

`CLAUDE.md` holds the orders. This holds the reasons and the traps. Moved out of `CLAUDE.md` on 2026-12-23, word for word.

## Hard rule 8

8. **A privilege column is never writable by the role it grants privilege to.** `accounts.role` decides whether `is_admin()` is true, and `is_admin()` is what the entire information-hiding model rests on. Anything of that shape gets three layers: column-level grants (revoke the table-level UPDATE *first*, or the column grant does nothing), `WITH CHECK` on the RLS policy, and a trigger backstop for future code paths that arrive with different grants. The same applies to `players.account_id`, which decides who owns a person.

Earned 2026-08-02. A player could run `update accounts set role='admin' where id=<self>` and take over the club: read every roster, every court assignment, every payment status, **demote Tara**, and reassign other players to their own account. See hard rule 9 for why the tests did not catch it.

## Hard rule 9

9. **Where a privilege boundary exists, write a probe that tries to cross it.** `information_hiding.sql` was green for the entire life of the bug above. It asserted `maria_is_not_admin = false` and then tested what a non-admin can read. It never attempted the transition. **A probe that only tests the state you expect cannot find a transition you did not think of.** `tests/sql/privilege_escalation.sql` attacks instead: eight attempts to escalate, each asserting the *resulting state*, plus one check that legitimate self-service still works so the hole cannot be "fixed" by breaking the product.

Assert the outcome, not the error. An UPDATE blocked by RLS affects zero rows and raises nothing, so `exception when others` alone would have reported a pass.

## Hard rule 11

11. **A grant you did not write is still a grant. Revoke before you grant, on
views as well as tables.** Supabase bootstraps `alter default privileges in
schema public grant all on tables to anon, authenticated`, so **every new
table and every new view is born with INSERT, UPDATE, DELETE and TRUNCATE
for both roles.** Adding `grant select` on top of that changes nothing.

**Functions too, and the role is PUBLIC.** Postgres gives PUBLIC EXECUTE on
every new function, and anon inherits it. `revoke ... from anon` alone is a
no-op while PUBLIC still holds it; write `from public, anon`, then grant
`authenticated` explicitly. 30 of 41 functions were anon-executable until
2026-09-01 because of exactly this (migration 20260902000001).

This matters more for a view than a table. Six of our views
(`clinics_public`, `my_registrations`, `clinics_admin`, `templates_admin`,
`registrations_admin`, `my_clinic_messages`) are simple enough that
Postgres makes them **auto-updatable** (hosted `information_schema.views`,
2026-11-14); the other five are not, but revoke-before-grant applies to all eleven; they were created without
`security_invoker`, so they execute as their **owner** (postgres); and
`relforcerowsecurity` is false, so the owner is **exempt from RLS**. A write
through a view therefore runs as postgres with RLS switched off. The
policies are not wrong, they are never reached. And a view's `WHERE` does
**not** constrain an `INSERT` without `WITH CHECK OPTION`, so
`where is_admin()` filtered reads and stopped no writes at all.

Earned 2026-08-13. Any holder of the publishable key inside the iOS binary,
signed out, could `delete from clinics_public` and destroy the whole
schedule, cascading through every registration and message. An ordinary
member could promote herself out of the Player Pool, mark herself paid, and
cancel a clinic. Fixed in `20260813000001_lock_down_view_writes.sql`, pinned
by `tests/sql/view_write_paths.sql`, verified red on 28 checks first.

**Do not "fix" this with `security_invoker`.** It is the obvious-looking
answer and it breaks the product: `authenticated` has no SELECT on the
locked base tables, so the entire information-hiding model depends on these
views reading with owner rights. The five `sanity_*` rows in that probe
exist to fail loudly if anyone tries it. For the same reason the
`security_definer_view` ERROR lints in Supabase's advisor (one per
owner-rights view; eleven views today) are **permanent and accepted**, not a
to-do list.

The general shape, and the third time this project has been bitten by an
implicit privilege: **enumerate what a role can do, never assume what it
cannot.** See also hard rules 8 and 9.

Two more facts from 2026-08-19 (migration `20260817000001_explicit_read_grants.sql`), recorded here because they lived only in that file's header: **a grant you did not write can also be taken away**, and it was, when the Supabase CLI moved from 2.90 to 2.115 and the inherited blanket SELECT vanished, breaking the app for every user until the grants were written down; and **RLS does not apply to TRUNCATE**, so `authenticated` could `truncate players` until the table-level privilege was revoked. A policy is not a privilege.

## Hosted is written by `supabase db push` and by nothing else

Earned 2026-08-13, immediately, by breaking it. The security migration was
applied through `mcp__supabase__apply_migration` because no `.env.local` existed
on the machine. It worked, and it silently stamped the remote ledger with its
own timestamp (`20260814011927`) instead of the file's (`20260813000001`).

Supabase matches applied migrations **by version string**, so the two
environments immediately disagreed: hosted had a version with no file, the repo
had a file with no version. The next `supabase db push` would have re-applied
that migration to a database where it had already run. It happened to be
idempotent `revoke`/`grant`, which is luck, not design. The next one will not be.

Repaired with `supabase migration repair --status reverted <mcp-version>` then
`--status applied <file-version>` (both rewrite the ledger only and run no DDL),
then verified with `supabase migration list --linked` showing every row paired
and `supabase db diff --linked --schema public` reporting no schema changes.

**Rule: `apply_migration` is for the local stack. Hosted gets `db push`.** If
`db push` cannot run because a credential is missing, the answer is to get the
credential, not to reach for a different tool that writes production.

| | |
|---|---|
| Local DB container | `supabase_db_FXE-Tennis` |
| Hosted project | `amnaxvznkadkgzdxzegw` (`fxe-tennis`, us-east-1) |
| Remote | `github.com/Volee-Team/FXE`, branch `main` |
| CI | `.github/workflows/probes.yml`, runs the full suite on every push and PR |

**No test fixtures in hosted, ever. Tara's real data is not a fixture.**
Clarified 2026-08-13, because the original wording ("the hosted database is not
seeded") read as a ban on putting anything in it, which was never the intent.

The line is between two different things:

| | Allowed in hosted? |
|---|---|
| Maria, Ken, Rob, "Tuesday Ladies 3.0+" and everything else in `supabase/seed.sql` | **No.** Fake people in a real roster, forever |
| Anything a probe creates | **No.** Probes write and delete. `capacity_race.sh` hard-deletes rows and is not transactional |
| Tara's real admin account, her real clinic templates, her real clinics | **Yes.** That is production data and the app is useless without it |

So the rule is: `supabase/seed.sql` is for local only, probes point only at a
throwaway Postgres (locally via `supabase db reset`, in CI on a fresh runner),
and **real content goes in through the same code path a real user would use**,
not a hand-written INSERT, so that the path itself gets exercised. Where no such
path exists yet, that is a missing feature to build, not a reason to hand-insert
around it.

Run a single probe:

```bash
docker exec -i supabase_db_FXE-Tennis psql -U postgres -d postgres -f - < tests/sql/pricing_and_revenue.sql
```

## Database

Local development runs against a real Postgres via `supabase start`. Migrations live in `supabase/migrations/`, seed data in `supabase/seed.sql`, probes in `tests/sql/`.

```
supabase start          # boot local stack
supabase db reset       # re-apply all migrations + seed
bash tests/run-probes.sh
```

Never apply a migration to a hosted project without running the probe suite locally first.

### `app_settings`

A small key/value table for **player-safe strings and switches**. Read by any authenticated user. **No client can write it today** (2026-09-12 audit): `authenticated` holds SELECT only and no RPC updates it, so the `app_settings_admin_write` policy is unreachable and every value is set by migration; an admin edit path is a backlog item, and until it exists the "no migration for a typo" benefit below is not real. Holds `payment_instructions`, Tara's exact wording, plus the six payment-policy keys added 2026-09-12 (`payments_enabled`, `cancel_cutoff_hours`, `late_cancel_fee`, `charge_fee_at`, `late_charge_needs_tap`, `zelle_allowed`), `card_required` and `courtesy_cancel_days` (2026-09-16), `waiver_version` (2026-09-21), `card_consent_text` and `card_consent_version` (2026-09-26), `payments_enabled_at` and `stripe_live_since` (2026-09-27, set at go-live 2026-10-14), and `level_check_enabled` (2026-11-06, false on hosted):

```
Payment can be made via zelle to fersctennispro@gmail.com (preferred) or Venmo FXE Tennis
```

Lower-case "zelle" and the missing terminal period are hers. Do not tidy them: a corrected string is not the string she specified. Read it through `public.payment_instructions()` rather than hardcoding the key. Pinned character for character by `tests/sql/schema_decisions.sql`.

It is a table rather than a Swift constant because the payment reminder body is composed server-side, so the string has to exist in the database anyway and two copies drift. It is a table rather than a SQL literal because a Zelle address is exactly the kind of thing that changes on a Tuesday, and baking it into a function body means a migration to fix a typo in an email address.

**Never put anything hidden in this table.** No location, address, map link, or directions, and nothing from the nine hidden facts. The information-hiding probe asserts that no key or value here is location-shaped or contains a link.

### Known local-environment defect

The local Supabase dev image segfaults the Postgres backend when a role without EXECUTE calls a function (any function, `SECURITY DEFINER` or not). Reproduced 2026-07-28 with a two-line throwaway function; `pgaudit` is the likely culprit. This is **not** a schema defect and does not affect whether the permission is correct. Probes therefore assert function ACLs with `has_function_privilege(...)` rather than calling and catching. Re-check whether this reproduces on the hosted project before drawing conclusions from it.
