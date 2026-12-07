# 0066. Juniors programs in Tara's order, a parent's note with a request, and ratings for the pros (2026-12-07)

## Decision

1. **Programs list in Tara's order**: Red, Orange, Recreational (Yellow),
   Junior Elite, Elite, then anything else (the winter camps), read from the
   ball in the program's name (`junior_program_rank`); within each, the
   weekday in the name, Sunday first (`junior_program_day`); then her own
   order number; then the name. In `list_junior_programs` (the 1.1.0 app's
   Programs page, so live the moment it is pushed), `junior_programs_for_child`
   and the sessions on a child's page.
2. **A note with a request for approval.** The parent writes the child's
   background; only Tara reads it (`program_approvals.request_note`, at most
   1000 characters, returned by `admin_program_approvals`, never by the
   parent's `my_program_approvals` and never to a pro). The app and the
   members' site ask for it when Request Approval is tapped, and Send waits
   for one. The server takes it as an optional third argument, so the 1.1.0
   app's two-argument call still works (pinned on hosted by
   `request_program_approval/2` in `scripts/hosted-smoke.sh`). A second
   request with a note fills in a request still waiting; once Tara has
   decided, nothing changes. Deleting the account clears its children's notes.
   Tara sees it under the request on her phone (Action Needed) and laptop.
3. **The description behind a "?"** beside the ages, as she asked, in place
   of 0065's "Details".
4. **Pros see each adult's rating** on Today and the week (`pro_today`,
   `pro_week` gain `adult_rating`). Decision 0025's "the column list is the
   contract" widens by this one column; `pro_role.sql`'s exact list moves with
   it, and every other hidden-fact name stays refused.
5. **The Programs page says where sign-up is**: "Sign up from your child's
   page in My Children." (Tony looked for it there.)

## Why

Tara, 2026-12-06/07: *"Just minimize basically description unless you click
On the '?' and increase 'age'. Should go Red Orange Rec Junior elite Elite. In
that order"*; *"When registering for a kids - have a box for parent to write
message - about the child's background - if they can be in junior elite based
on this feedback they write in box"*; *"I published some of the junior clinics
but looking on Tony's phone there's no way to sign the players up"* (he was on
the read-only Programs page); *"Can you also allow pros to see usta ratings on
everyone"*. John: *"do 2-5"*.

## Rejected

- **Ask Tara to renumber her programs.** Her order numbers had drifted (Red
  Dot 15, Orange Dot 30, Elite 15) across twelve programs; reading the ball in
  the name gives her order without her typing it, and her numbers still break
  ties.
- **Refuse a request without a note on the server.** The 1.1.0 app sends none;
  refusing would break every phone that has not updated. The new app and the
  site require it instead.
- **Ratings in the 105 rounds sheet too.** Not asked; the rosters carry them.

## How we would know we were wrong

A program Tara names some other way ("Green Ball", "Mini") sorts with the
camps; extend `junior_program_rank` and its `o1` rows. If she wants the note
optional, the Send button stops waiting for one.
