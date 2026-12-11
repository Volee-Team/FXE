# 2026-12-11: drop-in requests on Tara's phone

A parent's drop-in request (decision 0063) waited in Action Needed on Tara's
laptop only. Her phone's Action Needed now lists each waiting one, "Quinn
Brown (5) asked to drop in to Red Dot on Mon, Jan 11, 4:00 PM" with "Parent:
Sarah Brown", and the laptop's Approve and Decline (`admin_decide_dropin`). One
tap, as the program requests; answered or canceled meanwhile, the list
reloads and says so. No migration: `admin_junior_dropins` and
`admin_decide_dropin` already existed.

Tests: `JuniorSessionsTests.testTarasDropinRequestDecodesAndReads` (red with
the words changed) and `AdminFlowUITests.testAdminK2_ApprovesADropInFromThePhone`
(Tara approves a seeded request on the simulator; screenshots read back).

The fresh review: the row now carries the class time, as the laptop's does
(two sessions of a program on one day read apart); a request whose class
has started is not listed, since a request is open until the class starts
(spec 02); and a second tap while an answer is on its way does nothing.
The server still accepts an answer after the start (the laptop lists those
too); that is a separate change.

