# 2026-12-31: a club can go without kids' programs or courts

Toward another club (decision 0074, issue 262). `clubs/<club>/club.json` now has
`features`, true or false for each:

- `juniors`: My Children on Profile, Juniors on Manage, the Juniors tab on the
  laptop, Juniors as a clinic's audience, and the members' site's My Children
  pages.
- `courts`: the Courts tab on the laptop. Members see courts only when
  `courts_live` is on, as before.

Both are on for FXE, so nothing changes for its members. Off takes away every way
in; the code and the tables stay, and the server still answers. Checked by
`web/tests/club-features.spec.mjs`, `web/tests/play-stubbed.spec.mjs` and
`tests/apply-club.py`.

Seen on a simulator with both off, against a stand-in server: the doors are gone,
and Manage had shrunk to the middle, because the Juniors row was the only thing
holding it to full width. It is full width by itself now.

Review of both pieces found nothing that changes FXE, and four gaps for a second
club, closed here: the setup guide's last step now shows who is an admin, because
a wrong id changed nothing and looked like success; it says off is not a lock and
is chosen before the club opens; a leftover Juniors button no longer leaves the
admin page blank; and a test holds the switch in front of the app's two doors.
