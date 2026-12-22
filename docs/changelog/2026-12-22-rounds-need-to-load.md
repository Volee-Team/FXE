# 2026-12-22: rounds that did not load cannot be edited

Audit 2026-12-21, S5. When `clinic_rounds` failed on the phone, the Rounds
sheet showed every spot Open and still let Tara or a pro edit. A save replaces
a whole court, so the people already on it were cleared. The sheet now edits
only once the saved rounds (and, for a pro, the list to pick from) have been
read; until then it shows "Couldn't load the rounds." and Done. The laptop
already opened its box only after a good read.

Test: `ClinicExtrasTests.testRoundsThatDidNotLoadCannotBeEdited`.
