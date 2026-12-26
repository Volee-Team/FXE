# 2026-12-26: PR 221 live, and why Tara's phone showed no sign-ups from Wednesday on

## PR 221 is live

Merged at 14:28 New York, then `supabase db push` from `main`: courts
(switched off, `courts_live` is false), John an admin, drop-ins that follow
the program's approval (decision 0070), and one account per push token. Three
older device rows shared a token with a newer one; they were saved outside the
repo first, 452 rows became 449, and `devices_apns_token_key` now refuses a
second account on a token. Undo is in the header of `20261221000001`.

```
   20261211000004 | 20261211000004 | 2026-12-11 00:00:04
   20261211000005 | 20261211000005 | 2026-12-11 00:00:05
   20261211000006 | 20261211000006 | 2026-12-11 00:00:06
   20261213000001 | 20261213000001 | 2026-12-13 00:00:01
   20261221000001 | 20261221000001 | 2026-12-21 00:00:01
```

## "No sign ups for anything after that"

Tara, on her phone: *"I see nothing on my end for any reservations (on the
waitlist) for Wednesday and beyond."* The sign-ups were there, the first on
Wednesday's mini camp from 2026-12-22 14:50. Her list counts only the next 12
clinics (`loadCounts`, `.prefix(12)`), and canceled clinics, which the list
hides, used some of the 12: she had canceled the copies the mini camps
replaced. The count ran out on Tuesday 9:00, so every card after it had no
count and its Waitlist never reached Action Needed. Opening a clinic, and her
laptop, read the right numbers.

Fixed in this PR before she reported it (the blind audit): every clinic still
ahead is counted in one read (`AdminRepository.rosterCounts`, pinned by
`testEveryClinicAheadIsCountedAndAnOwingOneIsFound`). It reaches her phone
with 1.1.3 build 26.

**Why nothing caught it.** The limit showed nowhere: a card without a number
looks like a clinic without sign-ups.
