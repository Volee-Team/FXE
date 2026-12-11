# 0065. A program's ages decide who sees it; colour-coded program cards; program requests on Tara's phone (2026-12-06)

## Decision

1. **A child sees only the juniors programs inside their age.** The ages are
   read from the text Tara already types on each program ("Ages 3-6" is 3 to
   6, "Ages 10+" is 10 and up). Text that is not a range ("Level Based",
   "Junior Elite/Elite", empty) hides nothing. Both directions: a 10-year-old
   does not see Red Dot (3-6); a 9-year-old does not see "Ages 10+". The age
   is the child's age on today's New York date (the database's own date
   turns over at 7 PM there), the day the parent signs up, not the first
   class (question 190; John, 2026-12-07: *"sign up counts"*).
   - `junior_programs_for_child(p_child)` lists them; `junior_sessions_for_child`
     and `junior_clinics_for_child` leave out a program the child is outside
     of. The server filters, so the 1.1.0 app gets the sessions change the
     moment it is pushed; the Programs list needs the next app.
   - A program the child holds something live in (a session not over, a
     drop-in to come, a clinic not over that Tara has not removed them from)
     or has an open or approved request on stays listed, so nothing a parent
     holds disappears. An ended session or a declined request does not: a
     6-year-old who did spring Red Dot and turned 7 stops seeing it.
   - **Tara's approval stands over the ages** (`junior_program_approved`): a
     child she approved for a program sees its sessions and clinics and can
     book them. The sql-auditor found that without this an approval for a
     child outside the ages led nowhere (finding 2). John, 2026-12-07:
     *"keep override"* (rejected: refusing the parent's request outside the
     ages).
2. **Only Tara puts a child outside a program's ages into it.** A parent's
   sign-up, drop-in, registration or late request for such a child is refused
   (`age_out_of_range`, trigger `guard_junior_age`, on insert and on a move
   to another child, clinic or session); Tara is exempt, as in
   `guard_player_kind`, and so is a child she approved. A second tap on a
   drop-in already asked for still changes nothing. Her Add on the laptop asks first
   (`admin_junior_age_check`) and, outside the ages, turns into "Add anyway"
   with "{child} is {age}, outside {program}'s ages ({ages})." The check never
   blocks her: if it fails, the Add goes ahead.
3. **Program cards are colour-coded**, the name on its ball colour (red,
   orange, yellow, green, read from the name; navy for the Elites and camps),
   the ages in large type, the description behind "Details". App and members'
   site.
4. **Program approval requests show on Tara's phone**, in Manage, Action
   Needed, with Approve and Decline (the laptop's Juniors tab has had them
   since 2026-11-18).

Migration `20261207000001_junior_ages.sql`; probe `tests/sql/junior_ages.sql`.

## Why

Tara, 2026-12-06, testing as a parent on Tony's phone: *"Shae is 10 and can
see the red dot as an option. 10 is the worst age bc technically she could do
orange, rec, junior elite, or elite. So basically she shouldn't see red bc of
her age."* *"Basically anyone 7+ shouldn't see red dot."* And: *"Can we label
the orange dot Tuesdays with an orange line/bar/background color behind the
words? It just looks overwhelming a bit with all the words. I think maybe we
hide description and color coordinate these w 'ages' being but larger so
people see."* And on Tony's Junior Elite request: *"I don't see the request
on my phone but assume I would on pc?"*

John, the same night: hide in both directions, and *"hidden so tara can
individually add ... only make it so she specially adds them or it will be
like yo ts person is NOT at this lvl, pls confirm"*.

This reverses spec 01's line *"Never assign a group automatically from a
birthday"* only as far as Tara asked: nothing is assigned; a program outside
the ages is not offered, and she can still put anyone anywhere.

## Review

The sql-auditor, 2026-12-06, files only: nothing critical; four medium (an
ended session kept a program listed for good; an approval for an
out-of-age child led nowhere; the age turned over at UTC midnight; the site
would break if deployed before the migration), four low (a drop-in kept the
session but not its program, a second drop-in tap was no longer harmless,
the guard fired on insert only, a clinic Tara removed the child from stayed
visible) and seven probe gaps. All fixed in the same unpushed migration;
each fix has a probe row, red on the old body. The site falls back to
`list_junior_programs` while the function is missing (PGRST202), pinned by a
browser test. One left open: Tara cannot see when her wording stops the
ages being read ("Ages: 3-6", "3-6"); her six live texts all read as meant
(`scripts/hosted-read.sh`, 2026-12-07).

## Rejected

- **Separate min/max age columns Tara fills in.** One more field in her form
  for a fact she already types; the text is read instead. If she ever writes
  ages another way ("under 7"), that program hides nothing until the reader
  learns it, which fails open, never closed.
- **Colour as a stored field.** Her programs are named for the ball; the name
  is where the colour already lives.
- **Hide on the screen only.** An old app or a stale page could still sign a
  child up; the server refuses for the parent (hard rule 1's spirit: the
  database decides who can do what).

## How we would know we were wrong

A parent says their child cannot see a program Tara meant for them: her text
on that program says ages the child is outside of, or the reader misread it
(`junior_age_range` is pinned by `g1` in the probe). If she starts writing
ages in another form, extend the reader and its rows.
