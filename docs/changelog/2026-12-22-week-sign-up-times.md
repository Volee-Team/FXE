# 2026-12-22: a week's sign-up times on Tara's laptop

Tara, by text: *"is there anyway you could possibly open up next Weeks clinics
today at 1:30 for members and tomorrow morning at 8 AM for nonmembers? ...
This is a one-time thing just because Christmas is coming"*, and whether she
can do it herself.

The database always took an opening time per clinic (`admin_upsert_clinic`);
no screen sent one. Now each later week's heading on This week shows when it
opens and has **Sign-up times**: two times, saved on every adult clinic of
that week, draft or published. Juniors and canceled clinics are left alone.

- **The rule is unchanged** (decisions 0001, 0046, 0050): the next copied week
  is back on Thursday 8:00 and Friday noon. Once everyone else opens, members
  join the Waitlist too.
- **Edit keeps them.** The form always sends the start time, and the server
  answers a start time by working the openings out again, so any edit would
  have put Thursday back. An edit inside the same week now sends the openings
  back as they were.
- **Rejected:** a migration for the one week (needs the 2h20 iOS run, and she
  could not do it herself next time).

Test: `tools.spec.mjs`, "a week's sign-up times".
