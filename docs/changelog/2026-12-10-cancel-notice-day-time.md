# 2026-12-10: a player's cancel notice names the day and time

Tara, item 3 of her "New update for app" text: "If player cancels 105,
indicate which 105 day and time." Her notice read "Maria Alvarez canceled
105." and every 105 shares the name.

- `20261210000003_cancel_notice_day_time.sql`: `cancel_registration`, copied
  from the live definition, with one sentence changed. It now reads "Maria
  Alvarez canceled 105 on Thursday, Dec 17 at 9:00 AM.", New York time, the
  late-fee and note suffixes unchanged.
- `tests/sql/notification_copy.sql`: the three cancel rows. The Thursday row's
  day and time are written by hand from the fixture; the other two are built
  by a helper made of arrays and arithmetic, never `to_char`. Red twice, one
  break each: the old sentence (3 rows red) and the day taken in UTC (3 rows
  red).
