# 2026-12-11: Request Approval on a child's session and clinic cards

Issue 203 ask 3. In the app, a child's session or clinic card that said only
"Ask Tara for approval first." now has a Request Approval button under it,
while the child has never asked for that program. It opens the same sheet as
the Programs card on the child's page (with the parent's note), and Tara gets
the request alert from #206. A child who already asked, was approved or was
declined sees the card as before. `junior_sessions_for_child` already sent
`program_id`; the app now reads it. App only, ships in the next build.

Tests: `FXETennisTests/JuniorsTests.swift`, the three "card" tests (red with
the request check removed, and with `program_id` not read).
