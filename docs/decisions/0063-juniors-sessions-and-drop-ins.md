# 0063. Juniors phase 2, the server: school-year sessions, drop-ins, Elite by the day (2026-11-30)

**Overtaken in part (forward note added 2026-12-23):** a sign-up and a declined drop-in now tell the parent (`20261210000006`), so default 186 and "No notification" below no longer hold. The numbers this record gives three questions are off: in `docs/questions-for-tara.md` the program names are 173, when a session is charged is 174, Elite days are 184, notifications are 186, and there is no 175. The board report counts session fees and leaves drop-ins out (question 185).

**Narrowed by 0070 (2026-12-13, forward note):** "each date needs Tara's
approval" now holds only for a program that needs approval (Elite, Junior
Elite). In any other program a drop-in date with space is approved when
asked; a full date still waits for her.

**Changed by 0073 (2026-12-27, forward note):** a parent no longer needs
Tara's approval before signing a child up for a session. The sign-up waits and
she says yes or no.

**Status:** accepted by John, 2026-11-30. Built in
`supabase/migrations/20261203000001_juniors_payment_kinds.sql`,
`20261203000002_juniors_sessions.sql` and the review fixes
`20261203000003_juniors_sessions_review.sql`. Pinned by
`tests/sql/junior_sessions.sql`, `junior_dropins.sql`, `junior_money.sql`,
`junior_elite_days.sql`, `junior_grants.sql`, `junior_review.sql`,
`junior_capacity_race.sh` and `junior_delete_race.sh`. Not pushed to
hosted. The app, the members' site and Tara's laptop screens are built on it
next, for sign-ups opening 2026-12-15 (decision 0060).

## What John said (2026-11-30)

These override Tara's document (`docs/juniors/spec-2026-11-07.md`, section
02) where they differ.

- *"Tara adjust price, weeks, there's a sign up and she charges the card. Not
  a day to day. 1 group that is day to day, drop in."*
- Full-session sign-up: Tara makes a session for a program, its weeks and its
  price; a parent signs a child up; **Tara charges the card with her own tap
  after sign-up. Nothing charges automatically**, as clinics work today.
- Each weekday is its own purchase (her question 146: *"They can sign up for
  Monday and or Wednesday"*), each with its own cap. Confirmed: *"Red Dot
  allows 20 on Mondays and 20 on Wednesdays"* (question 167). No school-year
  sibling discount (147).
- Tara can change one child's price on a sign-up, for a late join or a deal.
  That covers the spec's prorated late join.
- **When a session is full** a parent asks for drop-ins, and Tara presses
  Approve. *"Drop out 'Request a Session Spot' entirely"*: there is no
  session waitlist and no offer.
- **Drop-ins for every group**, not behind a switch. Each date needs Tara's
  approval, even for an approved Elite child. A drop-in needs a saved card. A
  canceled drop-in is free before class; Tara charges after class, and a
  no-show is still charged. The parent can choose drop-ins over the whole
  session even when it is not full.
- *"1 group that is day to day"*: a per-session switch Tara sets, sign-up on
  by default. Nobody guesses which group.
- Member and non-member rates on every session, for the whole session and for
  a drop-in. A child's rate is by the **parent account's** membership: true
  when the account has an active adult player who is a member.
- Separate member and non-member opening date and time per session, set by
  Tara. Drop-ins: the same access for both.
- Days off: Tara lists skipped dates per session (question 166 is open).
- **Elite is different:** *"Elite should be sign up by the day, meaning only 12
  people can come, and is by drop in basis only, like it's kinda like the
  adults: reg opens on Thursday for the following week and on Friday it opens
  for nonmembers."* Junior Elite stays on the session model with the other
  groups (approval first for a whole session).
- **When an Elite day is full** (answered the same day): *it works like the
  adults*: the Waitlist, Tara moves children in (Move In before clinic day, an
  invitation on the day, decision 0047), charged after the day.
- Tara names and sets everything; no program name is hard-coded. On the
  2026-11-30 call she listed **six groups**: Red Dot, Orange Dot, Green Dot,
  Junior Elite, Elite and Yellow Ball Recreational (*"I'm gonna rename
  them"*). Phase 1 seeded the five of her document; she adds Green Dot and
  renames on the laptop (`admin_save_junior_program`). Which names parents
  see is question 174 (Alex's PR #163).
- Her words on drop-ins, the same call: *"there's a drop-in button that
  people can request to drop in. If it's not full, I can approve and I can
  charge them."*

## Decision

### 1. A session is one program, one weekday, a date range

`junior_sessions`: program, Tara's title, first and last date (both on the
weekday; `weekday` is derived from the first date), start and end time (New
York), a cap, four prices (member and non-member, whole session and drop-in),
the member and non-member opening times, `signup_open` (false: drop-in only)
and a status (`draft` / `published` / `canceled`). Tara writes them
(`admin_save_junior_session`), publishes and cancels them. **Tara sets the cap
per session**: a group's Monday and Wednesday are two sessions, so the same
number on each day is hers to type twice. Editing a session never changes a
sign-up's price (hard rule 7), and is refused if it would leave a requested or
approved drop-in on a date that is no longer a class (`date_has_dropins`).

`junior_session_skips`: Tara's days off. A class date is a date in the range,
on the weekday, not a day off (`junior_session_dates`). Taking a day off back
archives the row (hard rule 4). A day off over a live drop-in is refused.

### 2. Register for Session

`junior_sign_up(session, child)`, for the parent's own active child only, in
this order: the current junior waiver signed, a saved card that is not
declined, the session published and not canceled (and its program not
archived), sign-up open, program approval if the program needs it, the opening
for the family's membership, the last class not yet started, not already in,
then **the cap, counted under the session row's `FOR UPDATE` lock: the only
place a parent's booking decides capacity**, as `register_for_clinic` is for a
clinic. Full answers `session_full` and writes nothing. The price and
membership are snapshot on the row. Tara puts any child in past the cap,
window or approval (`admin_add_to_session`, capacity never blocks Tara,
decision 4), takes one out (`admin_cancel_signup`, the row kept), and sets one
child's price (`admin_set_signup_price`, marked `price_set_by_admin`; refused
once a fee is on its way). Can't Attend (`junior_cant_attend`) records a date
for her roster: no refund, no price change.

### 3. Drop-ins

`junior_request_dropins(session, child, dates)`: any session, full or not,
sign-up open or not, all dates or none. Waiver, card and own child as above;
**no program approval** (Tara's yes on each date is the gate). A child signed
up for the whole session does not also drop in. Requests hold no place.
Tara answers each date once (`admin_decide_dropin`, conditional, hard rule 3);
capacity never blocks her approval, and her day view
(`admin_junior_session_days`) shows signed up, Can't Attend, approved and
requested apart against the cap, as spec 02 asks. The parent cancels a
requested or approved date free until class starts (`junior_cancel_dropin`).
Tara marks a no-show once class has started (`admin_set_dropin_no_show`); it
still owes.

### 4. Money: Tara's tap, the existing pipeline, no edge function change

- Two payment kinds, `session_fee` and `dropin_fee`, in their own migration
  (an enum value cannot be used in the transaction that adds it).
- `payments.registration_id` becomes nullable beside `junior_signup_id` and
  `junior_dropin_id`; a check keeps **exactly one** of the three set, and a
  second check keeps the kind with its parent.
- **One live fee** per sign-up and per drop-in, by a partial unique index of
  the same shape as `payments_one_live_charge`.
- `admin_charge_junior_signup` (any time after sign-up) and
  `admin_charge_junior_dropin` (an approved drop-in, after class, no-show
  included) write one pending row, exactly as `admin_charge_player` does.
  `stripe-charge` sends every pending row.
- A live success marks the sign-up or drop-in paid
  (`payments_sync_junior_paid`, a new trigger; the clinic one is untouched);
  a live full refund unmarks it; test-mode money does neither.
- A refund row takes its charge's parent by trigger
  (`payments_refund_inherits_parent`), so `admin_refund_payment` and the
  webhook's dashboard-refund path, which copy `registration_id` (null for a
  junior fee), need no change.
- Canceling a session cancels its sign-ups, its open requests and its
  approved drop-ins still to be played, and every fee not yet sent for them;
  a deleted account's running bookings are given back with their unsent fees.

**Why no edge function changes.** Read and checked, not assumed:

- `stripe-charge` selects pending rows and sends any of them. For a non-refund
  row it first looks up the registration's clinic to skip a canceled clinic.
  With `registration_id` null that lookup is `registrations?id=eq.null`,
  which PostgREST answers 400 (`22P02`, checked against the local stack);
  supabase-js returns the error without throwing, the clinic status is
  undefined, and the charge goes on.
- The PaymentIntent's metadata `fxe_registration_id` is null, which stripe-node
  17.5.0 encodes as an empty value and Stripe treats as unset.
- `stripe-webhook` matches an outcome by the stored PaymentIntent id or by
  `fxe_payment_id` in the metadata, never by registration.

**For Alex and John:** it works, but the 400 is a logged error on every
junior charge, and a fee claimed in the instant before Tara cancels a session
is sent (the database cancels any fee still pending). When Alex next touches
`stripe-charge`, the guard should skip a row with no `registration_id` and
check the session instead. Not done here because Alex owns Stripe and the
server goes live without an edge deploy.

**Not on the existing money screens.** `payments_ledger`, the Held list,
`admin_money_disputes`, `money_rows` and `admin_board_report` read through
`registrations`, so junior fees are not on them; `admin_money_summary`'s
charged total does include them. They are left alone because the apps on
phones decode them. Instead Tara's juniors reads carry each fee's state,
payment id and Stripe code, and `admin_junior_fees_to_follow_up` lists every
held, declined or disputed junior fee with its id, for
`admin_resolve_held_payment` and `admin_resolve_decline`. Whether the board
report (Foxcroft's share) includes juniors is question 185.

### 5. Elite by the day is a clinic

**Replaced by 0071 (2026-12-26, forward note):** Elite is now a session a child
signs up for or drops in to, with drop-in dates that open week by week. What
follows still works for any juniors clinic.

An Elite day is a `clinics` row with audience `juniors`, tied to its program
by `clinics.junior_program_id` (`admin_set_clinic_program`; only a juniors
clinic carries one). Everything adult comes with it unchanged:

- windows from the service week (members Thursday 08:00, everyone Friday
  12:00, stored per clinic so Tara can override);
- You're In! up to the cap, then the Waitlist;
- Move In, invitations and Charge after the day;
- late requests and late cancels.

What it needed:

- **Program approval:** a trigger on `registrations` and `late_requests`
  (`guard_junior_program_approval`): a child reaches a clinic of a program
  that needs approval only once approved. Tara is exempt, as from every
  guard.
- **A read for the new app** (`junior_clinics_for_child`): the child's price
  and opening, the approval and the child's own registration, never a count.
  `clinics_public` still shows no juniors clinic, so the apps already on
  phones see nothing new (phase 0's rule, decision 0057).
- **The family's membership** (below), which `register_for_clinic` reads off
  the child's own row.

`register_for_clinic` itself is unchanged; the double-105 rule, the level
check and the Ladies/Men rule do not touch a juniors clinic named "Elite"
(probe e7 checks an adult is unchanged; every existing probe is green). The
pros still see a juniors clinic without its children until phase 3
(decision 0061, M4).

### 6. A child's membership is the family's

`family_is_member(account)` is the rule: an active adult player on the account
who is a member. The child's `players.is_member` is **kept equal to it** by
triggers rather than read through the function everywhere, so every existing
clinic path (the member window, the price, `follow_membership`) is right with
no change to its body:

- before any write to a child row, `is_member` is set to the family's (Tara's
  switch on a child changes nothing);
- after an adult's membership, Active switch or account changes, the
  account's children are set;
- after a child's membership changes, whatever changed it, the child's unpaid
  clinic registrations, sign-ups and drop-ins follow (decision 0055), except
  what has ended.

`is_member` stays Tara's column (hard rule 8): no client can write it, and the
triggers only ever copy the family's value.

## Defaults Tara has not confirmed

Each is a question in `docs/questions-for-tara.md`, section AL (176 to
187). Three more came from the 2026-11-30 call in Alex's PR #163, numbered
173 to 175, and touch this build:

- **173 (Elite):** built as John decided, day by day like the adults, with
  her Elite approval still needed, which is 173's default.
- **174 (the six names):** nothing is hard-coded; she names them.
- **175 (when a session is charged):** its default is "when the parent
  registers", as her document says. **What is built is John's 2026-11-30
  decision: Tara's own Charge tap, nothing automatic.** If her answer is "at
  registration", the change is a call to the charge function at the end of
  `junior_sign_up`, plus Alex on the Stripe side; until then the two must
  not both be read as decided.

| # | Default |
|---|---|
| 176 | Drop-ins open at the session's non-member opening, for members and non-members alike |
| 177 | A date Tara declined cannot be asked for again by the parent |
| 178 | Signing up for the whole session cancels the child's drop-ins on it still to come; one already played is still charged |
| 179 | Can't Attend can be reported until the class starts, and not taken back |
| 180 | Sign-up stays open until the last class starts; a late joiner pays the full price until Tara changes it |
| 181 | A parent account with no adult player of its own (a parent who does not play) is not a member family |
| 182 | Membership is still self-reported at sign-up (Tara corrects it on the profile); it now also sets the children's prices |
| 183 | A whole-session sign-up needs a saved card, as a drop-in does |
| 184 | Elite after Friday noon is the Waitlist for members too, and a non-member's child is never in automatically, exactly as adults (decision 0050) |
| 185 | Juniors money is not in the board report (Foxcroft's share) |
| 186 | No notification yet for a sign-up, a drop-in request, approval or decline: the words are hers (hard rule 13) |
| 187 | A drop-in keeps the price shown when the parent asked, even if Tara changes the session's drop-in price before approving (spec 02: approval is "at the originally displayed price") |

Also defaults of ours, not hers: at most 60 dates in one drop-in request; a
day off cannot be put over a live drop-in; Tara's day view counts the
sign-ups, not the sign-ups minus Can't Attend.

## What is not built here

- No app or web screen (next).
- No notification (184).
- Text Tara for Faster Approval is a client button that opens the parent's
  texting app; nothing on the server.
- Pros, walk-ins and Came/No-show for sessions are phase 3 (plan).

## Review (2026-11-30)

The sql-auditor read `20261203000001` and `20261203000002` before they went
anywhere. It found no critical issue. Every finding is fixed in
`20261203000003` and pinned in `junior_review.sql`; 16 of its first 19 rows
were red on `20261203000002` (the other three are states that already held).

| # | Finding | Fix |
|---|---|---|
| H1 | A held, declined or disputed junior fee was on none of Tara's money screens, and no junior read gave the payment id needed to resolve it | Her roster and drop-in list carry the fee's id and Stripe code; `admin_junior_fees_to_follow_up` lists every held, declined and open-dispute junior fee |
| M1 | A membership change repriced a session that had ended and a drop-in already played | Only a running session and a drop-in not yet played follow (decision 0055) |
| M2 | A child could hold the whole session and drop-ins on it, charged twice | Signing up (parent or Tara) cancels the drop-ins still to come (question 178) |
| L1 | Deleting an account while Tara switched the family's membership could deadlock | The deletion trigger locks the family's players first, adult then children; the sync locks children by id (`junior_delete_race.sh`, a deadlock with the lock taken out) |
| L2 | Canceling a session left past requests open, then approvable and chargeable | Every open request is canceled with the session |
| L3 | The backfill and a child moved to another account did not move the unpaid bookings | The follow hangs on the child's own membership changing; run once for existing children |
| L4 | `stripe-charge`'s clinic guard skips a junior fee only because its error is ignored | Not changed: noted above for Alex |
| L5 | A session of an archived program could be booked by id | `session_not_found`, as the list hides it |
| L6 | This record did not exist yet | This file |

### Second pass (2026-11-30)

The sql-auditor read `20261203000003`. No new deadlock or recursion, grants
clean; one medium and three lows, fixed in the same file (it is on no
database yet, as 20261118000002's second pass was). Six of the eight new
`junior_review` rows were red on the first version of the file.

| # | Finding | Fix | Rows |
|---|---|---|---|
| S1 | H1 missed refunds: a refund Stripe held or failed was on no list, and a fee refunded in full read "paid" | `junior_fee_state` says `refund_pending` and `refunded`; the follow-up list carries held and failed refunds with the refund's id | h1i, h1j |
| S2 | The follow-up list showed every old decline of a booking, and declines of bookings that no longer owe | Only the newest charge of a sign-up still in or an approved drop-in | h1k, h1k2, h1k3 |
| S3 | A child Tara moved to another account kept being billed to the old one | The child's unpaid, uncharged bookings still to come move to the new account, membership changed or not | l3b, l3c |
| S4 | Two rows passed on a substring, and the deletion race checked no end state | Exact counts beside them; the race asserts the sign-up given back and the child no longer a member | h1a2, m2b, `junior_delete_race.sh` |

**Not changed, noted:** Tara has no way to take back a drop-in she approved
(only the parent cancels, before class); `admin_set_dropin_price` to 0 is the
way not to charge one. If she needs a Remove, it is a small addition.

**The two local failures.** `grants_are_explicit` (six rows: `news_reads`
privileges, `card_required` and `courtesy_cancel_days` callable) and
`pro_role` r4 (two rows) fail locally on this branch and identically on
`main` after a reset from `main`'s own migrations (checked 2026-11-30, Supabase
CLI 2.90 here). No migration of this branch touches them.

**How the probes were proven:**

- 88 single-rule mutations of the latest function bodies (the review
  migration's where it replaced one), constraints, triggers and grants, each
  inside a transaction the probe rolls back, every one red on its own rows of
  the five first probes. `junior_review.sql` was red on `20261203000002` as
  above.
- `junior_capacity_race.sh` (12 and 24 racers at a cap of 3): 4 in with the
  session lock removed, exactly 3 with it.
- `junior_delete_race.sh`: a deadlock with the deletion trigger's lock
  removed, none with it.
- Every existing probe still passes except two rows of two probes that fail
  the same way on `main` locally (below).

## Tara's answers, 2026-12-01

Relayed by John, her words verbatim. Questions 176, 180, 182, 183, 185 and
186; the junior waiver (her first answer, "Will send asap") is still to come.

| Question | Her answer | What changed |
|---|---|---|
| 176 drop-in timing | "Drop ins anytime (we need to make it clear that drop ins are only when there is space. Like adults, I don't want juniors or their parents to see how many we are taking / capping at." | `junior_request_dropins` no longer waits for the public opening (20261203000004). Nothing a parent reads carries a cap or a count already; the "only when there is space" line is for the app and website screens, worded for John's approval |
| 180 joining late | "Yes they can. I will Prorate and “set price”" | Nothing: the default (full price, `admin_set_signup_price`) |
| 182 member rate | "Yes" | Nothing: the default |
| 183 card for a session | "Correct" | Nothing: the default |
| 186 notifications | "We have space today at 4pm! See you then" | Approving a drop-in tells the parent, with the class's own day ("today", or "on Monday, January 11") and time ("4pm", "4:30pm"): `junior_dropin_approved_text`, `admin_decide_dropin`. John approved the filled-in forms 2026-12-01. No notice on a decline or a sign-up |
| 185 board report | "Junior shows. Is it easy to NOT show drop ins tho on the report?" | `admin_board_report` counts session fees (collected, and owed once the session has begun), dated by the session's first class; drop-in fees stay off. Attendance, people and clinic counts are unchanged |

Pinned by `junior_dropins.sql` (d3, d6h, d6i, d12c) and
`junior_tara_answers_1201.sql`. Each rule was broken on its own and went red
on its predicted rows: the old board report (b1, b2), drop-in fees added to
it (b1, b4), the session week filter removed (b1, b4), the approval notice
removed (d6h), "today" never used (t3); the old drop-in timing turned d3a to
d3c red.

**Not settled:** 181 (a member parent who does not play) was not asked in
her text and keeps its default.

