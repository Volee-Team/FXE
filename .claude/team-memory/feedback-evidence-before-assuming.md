---
name: feedback-evidence-before-assuming
description: "Get the most evidence possible before assuming anything is wrong or changing anything; when someone reports what a screen shows, open that screen first"
metadata:
  type: feedback
---

Alex, 2026-12-22: before assuming anything is wrong, and before doing anything, gather the maximum amount of evidence possible.

**Why:** 2026-12-11. Tara said children had "requested approval" and she could only find them by searching. Four answers from code and data were each partly wrong. One look at her laptop settled it in two minutes: the Juniors tab's search showed a dark **Approve** button beside every child, including children she had already approved, so she read "Approve" as "this child asked". Nothing was broken except the label. Separately she was getting no notification for real requests, which only the `notifications` rows showed. Both were fixed the same day: an approved child now reads Approved, and she is told about each request (#203).

**How to apply:**
1. Restate what the person says they see, in their words.
2. Open that exact screen before forming a theory. Her laptop admin: Claude in Chrome after Alex signs in (the model never types a password), reading only, never clicking Approve, Save or Charge. The app: the simulator against the local stack.
3. Then read the stored data (`scripts/hosted-read.sh`), the code on `origin/main`, the open PRs and issues, and what was last said in the texts. The database says what is stored, not what a person sees.
4. Say what each source showed, and plainly what could not be checked. One source is a guess; two that agree are a finding.
