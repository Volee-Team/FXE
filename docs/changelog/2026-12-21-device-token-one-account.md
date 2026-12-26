# 2026-12-21: one phone's push token belongs to one account

Audit finding F1 (functions and money) and S2 (iOS stability), the same bug
seen from both ends.

## What was wrong

A push token identifies one app install on one phone. `register_device`
stored it per (account, token), so the same token could sit on two accounts.
That happens whenever a session ends without `unregister_device` running:

- a sign-out with no signal (the app clears the session anyway), or
- a session the server ended, which is what Tara's reset link does, and on
  that path the app never calls sign-out at all.

The next member to sign in on that phone registered the same token, the old
row stayed, and the push function, which sends to every token an account
has, put the first member's invitations, Tara's one-player messages and
cancel notices on the second member's lock screen.

## The fix

Migration `20261221000001_device_token_one_account.sql`:

- `devices.apns_token` is unique (`devices_apns_token_key`). Rows already
  stored twice are cut to the newest per token first (latest `updated_at`,
  ties by account id). The app registers on every launch, so the newest row
  is the account that last opened the app on that phone.
- `register_device` upserts on the token, so a token another account held
  moves to the caller. The caller's other tokens are untouched.
  `unregister_device` is unchanged.

Why a constraint and not only a delete in the function: with only "delete
the token from other accounts, then insert", two accounts registering the
same token at once both delete nothing and both insert. Tried on a
throwaway database: two rows. With the constraint the second call waits for
the first and then takes the row over: one row, owned by whoever committed
last.

Moving another account's row from a security definer function is safe
because a caller can only name a token it holds, no client can read a token,
and holding one means running the app on that phone.

## Tests

- New probe `tests/sql/device_token_exclusive.sql` (14 checks), written from
  the rule. Red on 7 rows with the old function, green after. The
  delete-then-insert variant without the constraint passes every row but
  `unique_index_on_apns_token`.
- `tests/sql/push_devices.sql`: the row that had Rob register Maria's token
  before unregistering it now only unregisters, because registering it would
  now (correctly) take it.
- `tests/push/run.sh` section g3: Rob registers a token, Priya registers the
  same one, a notification for Rob is `no_device` and the mock APNs gets
  nothing.

Where it ran: Docker was not running, so not the shared database and no
Supabase container. A throwaway Homebrew Postgres 14 cluster with a minimal
stub (`auth.uid()`, `accounts`, `devices`, its RLS policy and the grant
defaults), the 20260902000003 migration, then this one, then both probes;
deleted afterwards. The full suite and the push harness run in CI.

## After the sql-auditor review

- The cleanup and the constraint run in one DO block under an ACCESS
  EXCLUSIVE lock on `devices`, so no registration can slip a second row in
  between them.
- New `tests/sql/device_token_dedupe.sh` runs the migration file over
  planted duplicates in a rolled-back transaction: the newest row per token
  kept, a tie to the higher account id, a single token untouched. Red with
  the cleanup's `>` flipped to `<` (2 of 5 expectations missed), green with
  the real file, on the same throwaway Postgres 14.
- `push_devices.sql`'s `rob_left_no_rows` tested nothing once Rob stopped
  registering; Rob now registers and unregisters his own `tok-rob-1`. Red
  (actual 1) with his unregister removed.
- Two gaps the audit found that this does not fix are open rows in
  `docs/backlog.md`: a server-ended session with nobody signing in after
  still leaves the token, and `register_device` ignores `deleted_at`.

## Before `supabase db push`

1. Read only, on hosted: how many rows the cleanup will delete.

       select count(*) - count(distinct apns_token) from public.devices;

2. If not 0, save those rows to a file outside the repo first (the query is
   in the migration's header). Undo is re-inserting them after dropping the
   constraint.
