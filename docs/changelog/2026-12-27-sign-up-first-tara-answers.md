# 2026-12-27: juniors that need approval sign up first, and Tara says yes or no

Tara, before a mass email to parents: *"it's not very easy on my end to see who
has registered and needs approval ... let them sign up and then allow me to say
yes, they can come in or no, they cannot."* Decision 0073.

- **Server** (`20261226000002`): in a program that needs approval, Register
  leaves a `requested` sign-up unless she approved the child before. It holds no
  place, owes nothing and is in no count. Her answer is `admin_decide_signup`;
  the parent can take it back with `junior_cancel_signup`.
- **Her laptop**: Sign-ups to approve is the first thing on Juniors and on
  Action Needed, with a count on each session.
- **Members' site**: her line on the card and in Bookings, Cancel while it
  waits, and one plain line after a no.
- **The app is unchanged.** 1.1.2 and 1.1.3 show Register for Session because
  the server now says the child may register. What they cannot show yet is in
  the decision's known limits and checklist J14.

**Lesson.** Every reader of the sign-ups table was checked, not only the ones
that count: the readers that ask for `'in'` were right already, and the one that
asked for every row (`admin_junior_session_roster`) would have shown a waiting
child on Tara's phone as signed up. A new status is safe where the code names
the one it wants.
