# 2026-12-26: Tara's answers, built

Points 6, 7, 8, 10 and 11 of decision 0072 (checklist J13), four migrations:
`20261228000001`, `2`, `3` and `5`.

- **A late request on a full clinic** asks "Are you sure you want to add Jane
  Doe? Your clinic is full (8/8)." on the laptop and the phone, then puts them
  in. The server refuses first and sends the count; app 1.1.2, which cannot send
  the yes, still gets "That clinic is full now."
- **Tara is told** when a deleted account gives back an upcoming spot or an
  approved drop-in, and when a parent cancels an approved drop-in. A deletion's
  notice says "Deleted Player", since the deletion removes the name everywhere
  else in the same transaction.
- **"has been canceled" and "A spot opened in"** say the day and time, New York.
- **Held back: clearing an unlinked walk-in's details** (point 9). The review
  before the merge found that a one-day camp is a season of its own by our rule,
  so a walk-in on Monday, December 28 would have lost the parent's phone that
  night. It was never merged or pushed, and production had no walk-ins. It waits
  on branch `walkin-details-1226` for question 225.
- **Two lines of her copy**: the one under the membership question, and when a
  week's drop-ins open. The second needed the server: the closed dates are not
  sent, so a page cannot tell "not open yet" from "none left"
  (`dropins_open_later`).

`tests/sql/tara_answers_1226.sql` was written from the decision and was red
before the migrations; then each rule was broken alone, 24 breaks (the held-back point's among them), and rows went
red for every one. Two breaks passed at first (no admin check on "No room", and
the cleared walk-ins left on her list), so those two rows were added or fixed.
