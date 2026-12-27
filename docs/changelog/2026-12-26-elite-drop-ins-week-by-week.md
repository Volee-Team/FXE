# 2026-12-26: Elite drop-ins open week by week

Tara: *"they can sign up for the session or members get first dibs Thursday 8am
- Friday noon for the following week to drop in to elite. At noon Friday,
nonmembers can drop in for the following week."* Decision 0071; what is assumed
is questions 218 to 220.

- A session has a new tick on the laptop, "Drop-ins open week by week (members
  Thursday 8 AM, everyone else Friday noon)", off unless Tara turns it on.
- With it on, the server takes a drop-in only for a week that has opened to that
  family, and sends parents only those dates. No app release is needed.
- Every other session is as it was: any date, any time. Tara still approves
  each Elite date.

Checked on a private Postgres 14 with stand-ins, not Supabase's own: CI's SQL
job is the last word. The new probe runs the real functions at written moments
(Thursday 7:59:59, 8:00, Friday 11:59:59, noon) by giving them their own
`now()` inside its transaction; other probes can borrow that.

**Order on the day:** merge, then `supabase db push` straight after. The website
goes out by itself on the merge. Until the push has run, ticking the box and
saving fails; saving with the box left alone works.

**Undo:** untick the box on the session. Taking it out altogether is in the
decision record.
