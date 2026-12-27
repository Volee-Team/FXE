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
a no the parent reads "[name]'s spot in [clinic] wasn't approved."

## Decision

1. **In a program with `needs_approval`, Register always works.** A child Tara
   already approved for the program is in at once. Any other child's sign-up is
   `requested`. The other rules still refuse as before: the family's own child,
   the waiver, the card, the opening time, ages, full, over. A program that
   needs no approval is unchanged.
2. **A requested sign-up is not a sign-up yet.** It holds no place, is never
   charged, is on no roster and no pro's list, gets no session message, and is
   in no count and no report. Tara sees it in its own list.
3. **She answers each one**, `admin_decide_signup`, one conditional update. Yes
   makes it `in`, with everything a normal sign-up does. A full session asks
   her first and never stops her. No makes it `declined`: that parent cannot ask
   again for that session, as with a declined drop-in, and Tara can still Add
   the child.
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

## Known limits

- In 1.1.2 and 1.1.3 the card keeps showing Register for Session while the
  sign-up waits. Tapping it again changes nothing. The notification is the only
  place those parents read Tara's line. After a no the card says "Ask Tara for
  approval first." with no button. The members' site shows all of it.
- Tara's phone has no list of these yet, so she answers on her laptop
  (`docs/launch-checklist.md` J14).

## How we would know we were wrong

A parent says they were charged or told they were in before Tara answered, or
Tara misses one that waited.

## Undo

A new migration, never an edit to `20261226000002`. First answer or cancel every
`requested` row. Then put each function its header lists back to the version
named there, drop `admin_decide_signup`, `admin_junior_signup_requests`,
`junior_cancel_signup` and the trigger `junior_signup_approved_notice`, and make
the unique index `where status = 'in'` again. The two columns and the wider
status check can stay. Put the laptop page and the members' site back first:
they call the new functions.
