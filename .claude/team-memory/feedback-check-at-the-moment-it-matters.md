---
name: feedback-check-at-the-moment-it-matters
description: "When a change takes effect later (sign-ups opening, a charge, a send), schedule a check for that minute, and put every known risk in the text the person gets"
metadata:
  type: feedback
---

**Why:** 2026-12-22, Christmas-week early sign-ups. The times were set on 21 copied clinics and verified at noon. The review had found that a clinic made afterwards falls back to Thursday 8 AM. A draft of the text to Tara said so; the version that was sent did not. She then replaced most of the copies with her own clinics, so at the 2:30 PM opening 11 of 14 published clinics were still shut (count from PR #223). She found out by looking: "It's not open". Verifying the setup was true at noon and useless at 2:30. Since #223 a clinic added, moved or copied into a week takes that week's set times, and `sign-up-times-watch.yml` keeps checking.

**How to apply:**
1. Anything that takes effect later gets a check at that minute, on the live data, by a scheduled task or a watch that runs without being asked. Name the time in the reply.
2. A risk found in review ends in one of three places: fixed, in the text the person receives, or a backlog row. Dropping it while shortening a text is not one of them.
3. When someone else can change the data in between (Tara always can), check the outcome she wants (members can sign up), never only the rows that were edited.
