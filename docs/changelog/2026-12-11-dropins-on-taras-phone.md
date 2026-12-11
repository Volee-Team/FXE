# 2026-12-11: drop-in requests on Tara's phone

A parent's drop-in request (decision 0063) waited in Action Needed on Tara's
laptop only. Her phone's Action Needed now lists each waiting one, "Quinn
Brown (5) asked to drop in to Red Dot on Mon, Jan 11" with "Parent: Sarah
Brown", and the laptop's Approve and Decline (`admin_decide_dropin`). One
tap, as the program requests; answered or canceled meanwhile, the list
reloads and says so. No migration: `admin_junior_dropins` and
`admin_decide_dropin` already existed.

Tests: `JuniorSessionsTests.testTarasDropinRequestDecodesAndReads` (red with
the words changed) and `AdminFlowUITests.testAdminK2_ApprovesADropInFromThePhone`
(Tara approves a seeded request on the simulator; screenshots read back).
