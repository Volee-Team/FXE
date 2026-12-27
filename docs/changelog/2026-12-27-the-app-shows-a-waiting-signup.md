# 2026-12-27: the app shows a sign-up that waits, and Tara answers on her phone

App 1.1.4 build 27, the phone half of decision 0073 (checklist J14). 1.1.3 was
never uploaded, so this one carries it.

- **Parent**: the card and Bookings show Tara's waiting line with Cancel, or the
  line after a no, and never a second Register.
- **Tara**: sign-ups waiting are in Action Needed with Approve and Decline.
  Decline asks once more, Approve asks when the session is full, and tapping the
  notice opens the list.

An independent review found no blocker and two things worth fixing, each now
with a test seen red first:

1. With one place left, a quick Approve on two children skipped the question
   about the full session for the second one: her list still held the old count.
   A yes now counts at once on the session's other rows.
2. A sign-up in a state the app does not know fell through to Register. It now
   reads as closed. A new status on the server must never look like no sign-up.
