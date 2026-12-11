# 2026-12-11: Tara sees the pros' No-show marks on a session

Launch checklist J11. A pro marks Came / No-show on a session child from
their juniors week (decision 0068), but Tara's session roster showed only
Can't Attend. Migration `20261211000002` adds `no_shows` to
`admin_junior_session_roster`: the class dates a pro marked the child
No-show. A date set back to Came drops off (the row stays). Her laptop shows
it after Can't attend, as "No-show: Jan 11.". No money moves: a session is
paid up front.

Tests: `pros_juniors_week` w7a to w7c (w7c red with the No-show filter
removed); `juniors-sessions.spec.mjs` "a pro's No-show on a session child
shows on her roster" (red without the web line).
