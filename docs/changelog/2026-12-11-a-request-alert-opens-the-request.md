# 2026-12-11: a tapped request alert opens the request

Follow-up to #206 (issue 203 ask 1). Tara's alert for a parent's program or
drop-in request opened nothing when tapped, in the bell or on the lock
screen: the app looked the child up among level requests. It now opens her
Manage page, Action Needed first, where Approve and Decline are: a page
inside the bell, a sheet with Done from the lock screen. The Manage tab also
reloads when an alert arrives or is answered, so an answered request does not
stay on it. The "cancellations or replies" row is left off when the page is
opened from an alert, since it opens the bell. App only, ships in the next
build; older builds still open nothing.

Tests: `FXETennisTests/NotificationRoutingTests.swift`
(`testAParentsRequestOpensActionNeededForTaraOnly`) and the bell tap at the
start of `testAdminK2_ApprovesADropInFromThePhone`, both red with the new
route removed. The lock screen path was checked by hand on the simulator
with `tests/push/simctl-push.sh --latest`.
