# 2026-12-11: Text Tara for Faster Approval, and Message the group

Tara's spec of 2026-11-07, section 02, with John's answers of 2026-12-11.

**Text Tara for Faster Approval** (A1, B1). While a child's drop-in date is
still asking, the session card in the app and on the members' site offers
"Text Tara for Faster Approval". It opens the parent's own texting app with
"Hi Tara, I asked for Quinn to drop in to Red Dot on Mon Jan 11 at 4:00 PM."
written to Tara's number; the parent presses Send. It confirms nothing. The
number is the one Tara types once on her laptop's Juniors tab, "Number
parents text" (`admin_set_tara_text_phone`); until she does, no button shows.

**Message the group** (C1). A published session's page on her laptop has
Message the group: her words, read back first with how many it reaches, then
sent as a notification to every parent with a child signed up or an approved
drop-in still to come, and every pro, once each.

Migration `20261211000003`. Tests: `text_tara_and_session_message.sql` (25
checks; each rule broken once and its rows went red); `JuniorSessionsTests`
(the words for one, two and three dates, and the link; red with the join and
the encoding broken); `juniors-play.spec.mjs` "Text Tara" and
`juniors-sessions.spec.mjs` "her texting number" and "Message the group" (red
with the send and the refusal words broken); `JuniorsFlowUITests.
testParentSeesTextTaraWhileADropInIsAsking` on the simulator, screenshot read
back. The laptop test also caught her saved number arriving late over what
she had started typing; a late read no longer writes over it.

The wording of the laptop's "Number parents text" and "Message the group" is
option 1 of two put to John on 2026-12-11; his pick replaces it if different.
