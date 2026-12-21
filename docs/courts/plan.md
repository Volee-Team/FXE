# Court reservations: the build plan (2026-11-16)

John, 2026-11-16: *"lets get court reservatiosn up asap."* Tara has asked
twice: the dream list of 2026-09-12 (relayed by Alex) and the group text of
2026-11-05, *"maybe we should also have the court reservation system within
the app as well. Don't wanna rush anything."* In September she answered
question 42, "Courts stay on reservemycourt.com for now", with "Correct." This
plan replaces that answer once she agrees to a switch date (question 205).

This file is a plan, not a status. Rows that get built move to
`docs/architecture.md`. Open questions are 197 to 207 in
`docs/questions-for-tara.md` (section AQ), each with the default we build
until she answers.

## What the club uses today

They use reservemycourt.com (RMC2020), about $500 a year. Its public pages
(read 2026-11-16) describe rules the club sets:

- the shortest and longest booking;
- how far ahead people can book;
- how many reservations each kind of user can hold;
- how many they can hold at once;
- a cancellation cutoff;
- an optional fee through Stripe;
- an optional waitlist;
- weekly repeats;
- "Block" reservations the admin makes for rain-outs and clinics.

Its app books one court at a time and cannot see clinics.

**What we do better:** clinics already live in our database, so a clinic
holds its courts automatically. Tara no longer has to block them twice in two
systems.

## Releases: TestFlight testers first, then everyone

John, 2026-11-16: *"we are going to do the court booking just in testflight
until we are 100% sure tis good"*. Decision 0058 has the mechanism.

| Step | What | Needs App Store? |
|---|---|---|
| **1. Server** | Courts, hours, bookings and blocks; the booking and cancel functions; the testers list (`court_testers`, `courts_available_for_me`); probes written red first | No. Goes live as soon as it is green. Old apps see nothing new (new tables only) |
| **2. Tara's laptop** | The day grid of all five courts; block a court or a time; book or cancel for anyone; set the hours and rules; choose the testers | No. Built 2026-11-16 |
| **3. The app, testers only** | Book a Court on Home, My Courts on Profile, a reminder notification. Shown only on a TestFlight install that `courts_available_for_me()` allows | Yes: the first TestFlight build after 1.1.2. Courts stayed out of the juniors releases (John, 2026-11-17, *"yes leave courts out of 1.0.5"*) so juniors' winter sign-ups (2026-12-15) were not held up |
| **4. Everyone** | A migration John approves turns `courts_live` on (Tara's laptop cannot: it is locked) after her answers to 197 to 207, 206 and 207 above all; then the members' site (`web/play/`) gets Book a Court and My Courts, and the App Store app shows it | The switch is the server's; the App Store build must carry the screen |

The members' website does not book while courts are off: it is not a
TestFlight install, so the testers phase is the app only. The server and
the laptop go live when step 1 merges; the app's tester build is the first
TestFlight build after 1.1.2 (John, 2026-12-11: "get the court reservation
system working").

## Rules we build until she answers (each a setting she can change)

| Rule | Default | Question |
|---|---|---|
| Who can book | Members only (`is_member`, which Tara sets). Non-members see nothing, in line with hard rule 10 | 197 |
| Courts | 1 to 5, the same numbers as `court_number` | 198 |
| Hours | 7:00 AM to 9:00 PM every day | 198 |
| Length | 60 or 90 minutes, starting on the hour or half hour | 199 |
| How far ahead | 7 days, opening at 7:00 AM | 199 |
| Limits | Each account holds at most 1 booking per day and 2 upcoming | 200 |
| Price | Free; no card involved | 201 |
| Who is playing | The booker only; an optional "Playing with" note | 202 |
| Cancel | Any time before the start, from the app or the site | 203 |
| What others see | Taken or free, never who booked it | 204 |
| Clinics | A published clinic holds courts from its start to its end. How many and which courts: question 206. Until then, ceil(capacity / 4) courts counted from court 5 down, plus every court she assigns anyone to | 206 |
| Switch date | Not live for members until she picks a date; TestFlight testers only until then (John, 2026-11-16) | 205 |

## Data model

- **`courts`**: number (1 to 5), name, active.
- **`court_hours`**: one row per weekday, opens and closes on the New York
  wall clock, the same rule as clinics.
- **`court_bookings`**:
  - court, account, `starts_at`, `ends_at`;
  - status (`booked`, `canceled`), `canceled_at`, `canceled_by`;
  - `playing_with` note, `made_by_admin`.
  - **No double booking:** an exclusion constraint on (court, time range)
    where the status is `booked`. Two people tapping the same slot at the
    same moment get one booking and one clear "Just taken" (the
    capacity-race lesson, probed with a race test).
- **`court_blocks`**: court (or every court), time range, reason, made by
  Tara. A booking can never overlap a block or a clinic's hold. A block
  that Tara adds over existing bookings lists them for her to cancel; it
  never cancels anyone silently.
- **`court_settings`** in `app_settings`: the rules in the table above.

**Functions:**

- `court_day(date)`: every court's free and taken times for a member, with no
  names. A clinic's courts read taken like any other, so a member could guess
  a clinic's size from how many courts it holds. Accepted (John, 2026-12-13,
  on "make assumptions for everything": members already see clinic times;
  the other options were showing only a count of free courts, or hiding the
  court view around clinics).
- `courts_available_for_me()`: whether the member side would answer the
  caller (live, or a tester before the switch).
- `book_court`, `cancel_court_booking` and `my_court_bookings`.
- `admin_court_day`, `admin_block_courts`, `admin_book_court` and
  `admin_cancel_court_booking`. These show names and are Tara's only.

## How we know it works

- **SQL probes, red first:**
  - no double booking;
  - the per-account limits;
  - the hours and the window;
  - clinics and blocks hold their courts;
  - non-members are refused;
  - no booker's name reaches a member.
- **A 50-way race** on one slot through the API: exactly 1 booking.
- **Playwright** for the members' site and the laptop.
- **A UI test** for the app flow in the tester build.
