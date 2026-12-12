# 2026-12-11: the Approve a child search says Asked, and her texting number box is renamed

Issue 203 ask 2. Tara's Juniors tab on the laptop: a child whose parent asked
for the program in the picker now shows "Asked" with Approve and Decline, the
same two buttons as the request list above it, so she can decide it from the
search. Approved children still say "Approved" (or "Approved by you"); a child
who was declined or never asked keeps the plain Approve. Any message from the
search now shows under the search, not at the top of the tab.

John's picks of 2026-12-11: the label is "Asked" (not "Waiting for you"); the
box where Tara types the number parents text is "Your texting number" (was
"Number parents text"); the session button stays "Message the group".
Web only, no app build.

Test: `web/tests/juniors.spec.mjs`, "the search says Asked for a child whose
parent asked, and decides it there" (red before the fix at the "Asked" check).
