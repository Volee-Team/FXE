# 2026-12-26: juniors on Tara's phone

Tara: *"I don't see juniors on my phone, only pc. If possible def need to see
juniors on my phone"*. Her phone had only the drop-in and program requests, in
Action Needed.

**What she has now.** Manage > Juniors lists her sessions by program, in the
server's order: day, times, dates, how many are signed up, how many drop-ins
wait, and the cap. A draft says Draft; canceled and finished sessions are left
out. A session opens to its classes still ahead, each against the cap; the
children, with age, member or not, Can't Attend dates and the parent's phone
with Text and Call; and its drop-ins, with Approve and Decline on one that is
waiting. Nothing about money or setup can be changed there: that stays on the
laptop.

**Why a row above Today and not a word in the bar.** "Clinics", Players and
Stripe already fill the bar at large text sizes, and under Upcoming the row
would sit below a whole week of clinics, which is how it goes unseen again.

**A number that is missing says so.** The complaint of the same day was a count
that silently stopped. So each part of the page has its own "Couldn't load"
line, "Nobody is signed up yet." shows only once the server has said it, and a
count the server did not send reads "Couldn't load every count.", never 0.

No SQL changed. The four reads and `admin_decide_dropin` are the laptop's.
Rules in `FXETennis/Data/AdminJuniors.swift`, pinned by
`FXETennisTests/AdminJuniorsTests.swift`, each seen red with its rule undone.
