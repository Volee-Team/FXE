# 2026-12-28: one class, one fee

A pre-mortem ("it is January 10 and something embarrassing happened: what?")
walked the mini camps through the code and found a double fee nobody had hit
yet. A parent signs up and waits. At the gate a pro adds the child as a
walk-in, which is an approved drop-in. Tara says yes to the sign-up while the
class is on. Both rows then offered Charge.

`junior_signup_covers_dropins` now covers a started class too when the session
has only one class (20261228000006). A longer session is unchanged, and a
drop-in already charged or marked paid is never canceled. Live data that night:
no child was waiting or double-booked, so nobody was affected.

An independent SQL review then found the way around it: charge the drop-in
first, then Add the waiting child, and the sign-up could be charged as well. The
block moved to where the money leaves: `admin_charge_junior_signup` refuses
`already_charged` when that one class is paid for.

A second independent review, just before the merge, found the way round that
one: the drop-in's card is declined after her yes. Neither row is paid then,
both offer Charge, and only the sign-up's charge asked about the other. One
rule, `junior_one_class_fee_taken`, now answers for both, and both lock the
session, so two open tabs cannot each take one
(`tests/sql/junior_one_class_fee_race.sh`: two fees on the old functions, one
on the new). The lesson is the shape: a rule about two rows belongs in both
doors, and a one-sided guard passes every test written from its own side.

A review of the whole junior charge, before the first real one, found two more:

- A family with no saved card got "card was declined". Both junior charges now
  refuse `no_card_on_file` first, as the adult one always has.
- A fee queued while Stripe was unreachable said Processing with nothing on the
  page to send it. Opening the session now sends it, once per opening
  (`web/junior-sessions.js`). Sending twice is safe: one payment row, one Stripe
  idempotency key.

Left as it is: after a yes and then Remove, the child owes nothing for a class
played. Remove is Tara's own tap, and she can add the drop-in again.

The probe, `tests/sql/junior_one_class_one_fee.sql`, was red on the old
function first (two rows, `in|approved`), then green; each rule
was taken out once and seen red.

Questions 227 to 232 for Tara come from the same night. Two backlog rows
pointed at a fix that would have closed the only way to bill a child who came
while waiting; they now wait for question 227.

Three things CI said that this Mac could not. The roster drew itself again only
after sending a queued fee, and a Charge tap sent twice: where nothing answers
for Stripe, "Charge $20" stayed on her screen for both waits. It draws first
now, and one tap is one send. `tara_request_notifications` had Monday Jan 4
written by hand and dates counted from today, and the two met this week, which
turned `main` red. And the smoke test's "the PR run passes" now prints what was
odd when it does not.
