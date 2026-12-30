# One folder per club

Everything that belongs to one club is in its folder here. The code is the same
for every club (decision 0074).

| In the folder | What it is |
|---|---|
| `club.json` | name, coach, contact, links, app id, six colors |
| `logo.png` or `logo.webp` | the mark on a square of the club's main color, 1024 by 1024 or larger |
| `backdrop.jpg` | the court photo behind the screens |

Set up a club in its own copy of the repo:

1. Copy `clubs/fxe` to `clubs/<club>` and put in the club's own values and pictures.
2. `python3 scripts/apply-club.py <club>`
3. `python3 scripts/apply-club.py <club> --check` says every file matches.

The script refuses a folder with a missing value, a secret key, or colors people
could not read. `tests/apply-club.py` sets up a made-up club on every pull
request and fails if FXE's name, coach, links or colors show anywhere in it.

Never type a club's name or coach into a screen. Swift reads `Club.name` and
`Club.coach` (`FXETennis/Resources/Club.swift`); the website reads `CLUB`
(`web/club.js`). Both files are written by the script.

Not from the folder yet: which features a club has, its rules (sign-up times,
cancel cutoff, time zone), the database's and the server functions' own words,
the QR picture (`scripts/make-qr.swift`), and the privacy policy, which each
club approves for itself.
