# 2026-12-23: twelve blind audits, and the fixes

John: *"spin up a bunch of blind agents to audit yourself and the codebase"*,
then *"make the fixes where obvious or needed and anything that needs a
decision, table for me"*. Twelve read-only audits, one agent per area to fix,
fresh reviewers on the money, the database and the app. What was not fixed is
in `docs/backlog.md`; what is Tara's is questions 209 to 217.

The ones a person would have noticed:

- **Members' site:** coming back to the tab in the middle of sign-up closed
  the form.
- **Tara's app:** the Member and Active switches showed a change that had not
  been saved.
- **Juniors:** canceling a session told no family and flagged no refund.
- **Money:** a fee refunded in full could never be charged again; a charge
  whose webhook was lost stayed at Processing; a refund that failed was never
  heard of (`refund.failed`, a tenth event to tick on the live endpoint).
- **The app:** the crash reporter could crash the app on a deep call stack
  (the one report hosted holds, 1.1.1, 2026-12-18).
- **Privacy:** deleting an account kept a walk-in's name and phone.

## The one change that overwrites data: `20261223000006`

Its last statement clears the leftover words of accounts that are ALREADY
deleted and declines their waiting late requests. Before `supabase db push`,
run this on hosted and keep the answer in a private place, never in this
repository, which is public:

```sql
select 'junior_walkins' as t, w.id, jsonb_build_object('child_first_name', w.child_first_name, 'child_last_name', w.child_last_name,
       'parent_name', w.parent_name, 'parent_phone', w.parent_phone, 'note', w.note) as old
  from junior_walkins w join players p on p.id = w.player_id join accounts a on a.id = p.account_id where a.deleted_at is not null
union all
select 'registrations', r.id, jsonb_build_object('cancel_note', r.cancel_note)
  from registrations r join players p on p.id = r.player_id join accounts a on a.id = p.account_id
 where a.deleted_at is not null and r.canceled_by = a.id and r.cancel_note is not null
union all
select 'late_requests', l.id, jsonb_build_object('message', l.message, 'status', l.status, 'resolved_at', l.resolved_at, 'resolved_by', l.resolved_by)
  from late_requests l join players p on p.id = l.player_id join accounts a on a.id = p.account_id where a.deleted_at is not null and (l.message is not null or l.status = 'pending')
union all
select 'court_bookings', b.id, jsonb_build_object('playing_with', b.playing_with)
  from court_bookings b join accounts a on a.id = b.account_id where a.deleted_at is not null and b.playing_with is not null;
```

Undo: for each saved row, `update <t> set <field> = <old value> where id = <id>`.
Delete the saved file once the change is accepted. The functions are undone by
a new migration with their previous definitions; `payments.replaced_at` can stay.

The website goes out by itself on the merge. Until `supabase db push` has run,
the button that cancels a junior session says families are told and tells
nobody, and Remove on a drop-in fails: push straight after, and Tara reloads
her page once.

Order on the day: merge, save the backup, `supabase db push`, then the edge
functions (`stripe-charge`, `stripe-webhook`, `push`, `review-submit`), then
the tick for `refund.failed` in Stripe.

## The last reader

A fresh reviewer read the two review rounds nobody else had seen. Nothing
serious; five small things, all fixed the same day: Move In, Invite a player and
Add guest wait until the guests are counted, so "your clinic is full" is never
skipped; a list asked for by one person is not saved for the next one to sign
in; an older answer no longer clears the line of a newer failed load; a cancel
whose answer was lost reads the page again; Add Walk-In and Rounds close as soon
as they have saved. The first four have a test each, seen red with the fix
undone; the button states and the closing order do not.
