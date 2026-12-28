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

The probe, `tests/sql/junior_one_class_one_fee.sql`, was red on the old
function first (two rows, `in|approved`), then green; each of the three rules
was taken out once and seen red.

Questions 227 to 232 for Tara come from the same night. Two backlog rows
pointed at a fix that would have closed the only way to bill a child who came
while waiting; they now wait for question 227.
