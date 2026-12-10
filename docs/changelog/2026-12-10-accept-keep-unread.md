# 2026-12-10: a lock-screen Accept refused for a card or waiver stays unread

John, 2026-12-10 ("keep unread"). Accept on the lock screen that the server
refuses for the player's own reason (`card_required`, `card_declined`,
`waiver_required`) moves nothing and leaves the invitation open (decision
0040), but the app marked the invitation read, so it slipped out of sight. Now
it stays unread, as it already did for a lost signal; the notice saying why
still posts. A refusal because the invitation changed is still read.

Test: `InvitationActionTests.testARefusalAboutTheirOwnCardOrWaiverLeavesItUnread`,
red on all three codes with the old behaviour put back.

The batch review added `junior_waiver_required` to the refusals that leave the
invitation unread (a parent's Accept for a child without the junior waiver).
