**2026-12-28** — **Tara is told about junior fees she has not charged.** An adult
clinic that ended with fees waiting is in Action Needed; a junior class never was,
so a drop-in she skipped read "Not charged yet" inside its own session's page and
nowhere else. The first junior charges are due after the camp of 2026-12-28.
`admin_junior_fees_not_charged` (20261228000008) gives one row per class day once it
has ended, and the laptop shows it with the amount and Open. A session's sign-ups
count from its first class. Every row can be cleared by charging: declined, resolved,
canceled, free and no-card bookings are left out. She sees it and nobody else does.

Rejected: reading each session's list from the page (one request per session, more
every week), and counting unpaid drop-ins only (with those charged the row would go
while a sign-up of the same day was still owed).

Review found the rule "one class, one fee" and the minute a class ends were not tested
here, and that fees already paid were looked up on every load. All three are fixed.
