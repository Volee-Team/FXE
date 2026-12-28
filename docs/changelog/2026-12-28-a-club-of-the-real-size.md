# 2026-12-28

**Every page on a club the size of the real one.** The seed has six clinics, so
two kinds of fault cannot show in a test: a list cut short (2026-12-26, at 12) and
one request per row. `scripts/size-check.sh` fills the local database with 710
accounts, 246 clinics, 4,071 registrations and 2,061 payments (hosted today: 523,
170, 2,458 and 1,039), walks every page of Tara's laptop and the members' site, says
what each costs, puts the seed back, and fails on a read repeated more than 12
times, a list that stopped at exactly 1000 rows, an error, or a page wider than the
screen.

**What it found.** Drawing the Players list asked `child_waiver_status` once per
child: 128 requests today, at sign-in and again on every search, one more for each
child who joins. `admin_child_waivers` answers for all of them in one. Signing in
went from 198 requests to 49 at that size. Seen red on the old page ("read 150
times").

**What it did not find.** Registrations (2,458) and payments (1,039) are past the
1000 rows the API gives at once, and nothing is cut: the pages read in pages
(`web/read.js`), and the phone reads one week. Searching 859 players takes half a
second, Show earlier on 246 clinics keeps the page busy for 0.12 seconds.

Times are from a database on the same Mac, so they say what the page does and not
what the internet adds. The iPhone app is not walked.
