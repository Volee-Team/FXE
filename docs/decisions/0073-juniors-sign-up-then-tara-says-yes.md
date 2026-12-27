# 0073. Juniors that need approval: sign up first, Tara says yes or no after (2026-12-27)

**Status:** accepted; the rule is Tara's. Replaces "approval first" for a
session sign-up (decisions 0061 and 0063); everything else in both stands.
Built in `supabase/migrations/20261226000002_sign_up_first_tara_says_yes.sql`.
Pinned by `tests/sql/signup_then_tara_decides.sql`,
`tests/sql/signup_answer_race.sh`, `juniors-play.spec.mjs` and
`juniors-sessions.spec.mjs`. Number 0072 belongs to a branch that merges after
this one.

## What Tara said (2026-12-27)

> There seems to be a fair amount of confusion on their end, and also it's not
> very easy on my end to see who has registered and needs approval for junior
> lead and elite. For now, can you just remove the rule that they need approval
> to sign up? Instead, let them sign up and then allow me to say yes, they can
> come in or no, they cannot. Don't call it a waitlist, maybe just call it Tara
> will confirm your spot in the clinic momentarily.

Alex texted back three defaults the same day (question 226): children already
approved go straight in; the Monday and Wednesday mini camps change too; after
a no the parent reads "[name]'s spot in [clinic] wasn't approved." She answered
the first two at 15:07, "Yes to all"; the third was not in that text.

## Decision

1. **In a program with `needs_approval`, Register always works.** A child Tara
   already approved for the program is in at once. Any other child's sign-up is
   `requested`. The other rules still refuse as before: the family's own child,
   the waiver, the card, the opening time, ages, full, over. A program that
   needs no approval is unchanged.
2. **A requested sign-up is not a sign-up yet.** It holds no place, is never
   charged, is on no roster and no pro's list, gets no session message, and is
   in no count and no report. Tara sees it in its own list. One that was never
   in (`never_in`) is not a canceled sign-up either: taken back, or closed with
   its session or account, it is not on the roster. One she approved and later
   removed is.
3. **She answers each one**, `admin_decide_signup`, one conditional update. Yes
   makes it `in`, with everything a normal sign-up does. A full session asks
   her first and never stops her. No makes it `declined`: that parent cannot ask
   again for that session, as with a declined drop-in. **Her newest word wins:**
   if she approves the child for the program after the no, Register works again
   and the child goes straight in (`junior_no_stands` compares the two times),
   and her own Add replaces the no. Once the last class has ended nothing is
   left to answer: the request leaves her list and an answer is refused
   (`session_over`).
4. **A yes is for that session, not the program.** Approving the child for the
   program stays its own button. A child approved for the program while a
   sign-up waits still needs her yes on it.
5. **A parent may cancel while it waits** (`junior_cancel_signup`). Whichever
   lands first, her answer or the cancel, stands; the other is told it changed.
6. **Notices.** The parent gets Tara's line when it waits, "Ava is in Junior
   Elite, Mondays at 5:00 PM, starting Jan 4." on a yes (approved 2026-12-10),
   and the line above on a no. Each admin gets one per new request, inside the
   same 10 a day per parent as drop-in and program requests.
7. **Drop-ins stay as they are** (0070, 0071): each date in these programs still
   waits for her, and a waiting child may ask for single dates.
8. **The App Store app cannot change today**, so the server speaks to it: the
   sessions read calls the child approved where the family may register, which
   makes 1.1.2 and 1.1.3 show Register for Session; the programs read stops
   offering Request Approval. `needs_approval` stays true, so their drop-in
   words stay right.

## Left alone

An Elite day made as a clinic (`clinics.junior_program_id`) still asks for
approval first. Hosted has none (0 rows, `scripts/hosted-read.sh`, 2026-12-27).
If Tara makes one, only children she approved for Elite can register for it.

## Rejected

- **Turning `needs_approval` off on the programs.** One switch and no code, but
  every child would be in at once and charged like the rest, with no yes or no.
- **Holding a place while it waits.** A child she may say no to would keep out
  one she said yes to.
- **A new version of the read for old phones.** Two answers to one question.
- **One tap for Decline.** It is final for that parent, and the rows move up as
  each is answered, so it asks once more. Approve stays one tap: she can remove
  a child she let in.

## Known limits

**On app 1.1.2 and 1.1.3 a parent sees no change on the screen after
Register.** The button stays, and tapping it again changes nothing. The only
signs are the notification and the bell, which carry Tara's line. The members'
site shows all of it. In the same apps:

- After a no, the card says "Ask Tara for approval first." with no button. That
  is wrong: she was asked and said no.
- Nothing takes back a sign-up that waits, and the child cannot be removed until
  Tara answers. The members' site can cancel it.
- Tara's phone has no list of these, and a `signup_request` notice opens the
  child's page. She answers on her laptop.

What 1.1.4 changes, all of it (`docs/launch-checklist.md` J14):

1. `JuniorSessionPlan.action` (`FXETennis/Models/JuniorSessions.swift`): two new
   answers before `signupOpen` is read, waiting (`my_signup_status` is
   `requested`) and declined (`declined`).
2. `FXETennis/Views/ChildSessionsSection.swift`: waiting draws Tara's line and
   Cancel, which calls `junior_cancel_signup` with `my_signup_id`; declined draws
   "{child}'s spot in {program} wasn't approved."; neither draws Register.
3. `familyBookings` (`JuniorSessions.swift`) keeps `requested` sessions, with
   her line in place of You're In!.
4. `outcome(for:)` (`JuniorSessions.swift`): `signup_not_open` and
   `signup_declined` read "That just changed. Here's the latest."
5. `FXETennis/App/NotificationRouter.swift`: `signup_request` opens Action
   Needed, as `program_request` and `dropin_request` do.
6. Tara's phone: the list from `admin_junior_signup_requests` with Approve and
   Decline (`admin_decide_signup`), how many wait, and the full-session question.

**An Elite day made as a clinic** still needs approval first, and since no
program offers Request Approval any more, a parent of a child who is not
approved has no way to ask for it in the app or on the site. Tara would approve
the child herself on the Juniors tab.

**A child already approved for the program, whom she then says no to for one
session**, stays out of that session for the parent, because the no is newer.
Approve on the program does nothing then (it is approved already); Tara's Add
puts the child in.

## How we would know we were wrong

A parent says they were charged or told they were in before Tara answered, or
Tara misses one that waited.

## Undo

Rehearsed 2026-12-27 on a local database holding every kind of sign-up: the
rows that were `in` or `canceled` came through unchanged, all twelve functions
matched their old bodies, and `origin/main`'s 97 SQL probes passed.

1. **Tara answers what she can first.** The undo closes what is left without
   telling anyone.
2. **One new migration**, never an edit to `20261226000002`, in this order:
   1. `update junior_session_signups set status = 'canceled', canceled_at = now()
      where status in ('requested', 'declined')`. First, because the old
      functions know only `in` and `canceled`, and the old roster shows every
      row. These then read "Canceled" on her roster.
   2. Drop the trigger `junior_signup_approved_notice`, then
      `admin_decide_signup`, `admin_junior_signup_requests` and
      `junior_cancel_signup`.
   3. Put each of the twelve functions the migration's header lists back to the
      version named beside it, with `create or replace` (it keeps the grants).
   4. Drop `junior_no_stands`, last: two of those functions called it.
   The three columns, the wider status check and the index stay. With only `in`
   and `canceled` rows they change nothing.
3. **In the same PR, the files that count functions:** run
   `scripts/gen-smoke-functions.sh` after a reset
   (`scripts/hosted-smoke-functions.txt` loses four), take the four out of
   `tests/sql/junior_grants.sql` and its count from 55 to 51, take
   `junior_no_stands` out of the list in `tests/sql/grants_are_explicit.sql`, put
   `junior_sessions.sql` s7 back, and remove `signup_then_tara_decides.sql` and
   `signup_answer_race.sh`.
4. **The database goes first, the web pages after, or not at all.** This laptop
   page reads a missing `admin_junior_signup_requests` as nobody waiting, and
   the members' site still knows "Ask Tara for approval first." and Request
   Approval. The other way round is wrong: the old laptop page has no list, so
   sign-ups would wait unseen.
