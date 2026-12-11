---
name: feedback-look-at-the-real-screen
description: When Tara or a player reports what they see, open the real screen (her admin in Chrome, the app in the simulator) before explaining; never explain from code or the database alone
metadata:
  type: feedback
---

When Tara (or a parent, a pro, John) reports what a screen shows, **look at that exact screen before explaining anything**. Her laptop admin: sign in through Claude in Chrome (Alex signs in; the model never types a password) and read it with `get_page_text` and screenshots, without clicking Approve, Save, Charge or anything else that writes. The app: build, install and drive it in the simulator against the local stack. The database (`scripts/hosted-read.sh`) tells you what is stored. It does not tell you what a person sees.

**Why:** 2026-12-11. Tara said kids "requested approval" and she could only find them by searching. I answered from code and data in four rounds, each one partly wrong (first "only her phone list misses them", then "her laptop shows them"), and Alex had to push back each time: *"It's okay if you're wrong... Let's just figure out what's happening."* One look at her laptop settled it in two minutes. The Juniors tab's "Approve a child" search shows a dark **Approve** button next to every child, **including children she has already approved**. A search for one first name showed three children: two already approved for Elite Mondays, one never asked for, all three looking identical. So she read "Approve" as "this child requested approval." Separately, she gets **no notification** for a program request or a drop-in request (her `notifications` rows hold only LATE_REQUEST, player_canceled and invitation_accepted), so real requests sit until she opens the tab.

**How to apply:**
1. Restate what the person says they see, in their words.
2. Open that screen and capture it before forming a theory.
3. Then query the data to explain why the screen looks that way.
4. Report the screenshot and the rows together, and say plainly what you could not see. For example, a parent's phone shows a request that never saved: no server log was readable on 2026-12-11.

Related: [[feedback-how-alex-works]] (verify on simulator or browser the first time), [[reference-tara-review-page]].
