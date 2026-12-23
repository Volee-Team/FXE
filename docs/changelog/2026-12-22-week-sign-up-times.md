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

## Same afternoon: 11 of 14 clinics still opened on the 24th

Tara moved members to 2:30, then canceled most of the copied week and added
her own mini camps. At 2:44: *"Says opens 24th still and no one can sign up for
members"*. Sign-up times sets the clinics that exist when she presses Save; a
clinic added to the week afterwards, or moved into it, still got the normal
Thursday and Friday. John ran one update on hosted at about 2:46 (11 rows, no
sign-ups on any of them), checked by a read straight after.

Now a clinic that is added, moved or copied into a week takes that week's set
times (`timesSetFor` in `web/index.html`). If the week holds two different sets
it keeps the normal ones, and the heading says "Sign-up times differ by
clinic."

- **Why the page and not the database:** the laptop is the only place clinics
  are added, moved or copied, and a web change is live the same day. A table of
  week times is the next step if a second place ever makes clinics.
- **The lesson:** the times were checked before she published, not after. The
  state that matters is the published week.

Tests: `tools.spec.mjs`, the same test (moved in, added, and added to a normal
week) and "copy to next week".
