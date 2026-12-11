# 2026-12-11: the Approve a child search says Approved

Tara's Juniors tab on the laptop: the Approve a child search showed Approve
next to every child, including children already approved for the chosen
program, so she read Approve as "this child asked" (Alex saw it on her screen,
team memory feedback-look-at-the-real-screen). A child already approved for
the program in the picker now shows "Approved" (or "Approved by you" when she
approved them), with no button; a child who asked, was declined or never asked
keeps Approve. Changing the program redraws the results. Web only, no app build.

Test: `web/tests/juniors.spec.mjs`, "the search says Approved for a child
already approved for that program" (red before the fix, and red again with the
program match taken out).
