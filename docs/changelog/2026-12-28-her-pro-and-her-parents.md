# 2026-12-28

Three of Tara's asks of the morning (`docs/roadmap.md`), for the app after 1.1.4
and for the members' site.

**A tapped message brings all its words.** One of her pros: *"when the messages
are long and I click on them they don't pop up anywhere on the app"*. A tap opens
the clinic, and a clinic page shows its messages only to the players on it. A
parent tapping a message about their child had the same gap. The words now sit
above the page the tap opened, for messages and cancellations. The push already
carried them, so the server did not change.

**Registering comes before the drop-in days.** *"There's confusion with people
clicking on the days under drop-in and not registering for the clinic."* While a
session can be registered for, its days wait behind the Request Drop-In (or Drop
In) button. Drop-in only sessions, and ones not open yet, are as before.

**A parent's Home lists the children.** The list under My Children, on Home too.
It never dropped a session that was over and called a one-day camp "Mondays":
`my_junior_bookings` now says a session's first and last day (20261228000012), and
both lists read them.

**After the independent review.** It found nothing that blocks a merge. One fix:
a failed read of the children's waivers now says "Couldn't load everything."
instead of nothing. The checks GitHub runs in seconds had not been run before the
35 minutes on the simulator, and two of them would have refused the branch; the
gate now runs them first (`.claude/hooks/gate.sh`).

**Two browser tests failed on Sign In, and the page was not at fault.** Their
recordings show scripts that never arrived: Python's `http.server` lets five
connections wait and resets the rest, and the admin page asks for eleven at once.
A burst of 480 requests lost 33 on it and none with a longer queue
(`web/playwright.config.mjs`).
