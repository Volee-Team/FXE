# 2026-12-22: rounds that did not load cannot be edited

Audit 2026-12-21, S5. When `clinic_rounds` failed on the phone, the Rounds
sheet showed every spot Open and still let Tara or a pro edit. A save replaces
a whole court, so the people already on it were cleared. The sheet now edits
only once the saved rounds (and, for a pro, the list to pick from) have been
read; until then it shows "Couldn't load the rounds." and Done. The laptop
already opened its box only after a good read.

Test: `ClinicExtrasTests.testRoundsThatDidNotLoadCannotBeEdited`.

From the fresh review, same day:

- A Rounds save that failed part-way threw away the picks, and the next Save
  sent nothing and closed as if it had worked. The picks now stay.
- A pro whose list failed on a second read lost the editor. The last good list
  stays.
- Someone already on a court stays pickable when the roster or the guests
  failed to load, so the spot never looks open.
- Laptop: "Your texting number" and the board percentage could be saved blank
  after a failed read (no number, 0%). Both now refuse. Edit shows why it
  could not open, and a slow Edit never fills another clinic's form.
