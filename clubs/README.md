# One folder per club

Everything that belongs to one club is in its folder here. The code is the same
for every club, and there is one repo (decision 0074). The repo itself always
holds FXE's files, so the tests run once and every club ships the tested code.

| In the folder | What it is |
|---|---|
| `club.json` | name, coach, contact, links, app id, six colors |
| `logo.png` or `logo.webp` | the mark on a square of the club's main color, 1024 by 1024 or larger |
| `backdrop.jpg` | the court photo behind the screens |

Set up a club:

1. Copy `clubs/fxe` to `clubs/<club>` and put in the club's own values and pictures.
2. `python3 scripts/apply-club.py <club> --to <new folder>` makes a copy that is
   ready to build, with that club's name, colors and logo. It needs Pillow.
3. Build the app and deploy the website from that copy. To update a club, make a
   new copy from the latest code.

4. On the new club's database, just before its coach signs up, name the first
   admin. It works once, for the account created with that email, and until then
   nobody is an admin. Never put a coach's email in this repo, which is public.

   ```sql
   insert into public.admin_settings (key, value)
   values ('first_admin_email', '<coach email>');
   ```

After changing FXE's own folder: `python3 scripts/apply-club.py fxe`.

The script refuses a folder with a missing value, a secret key, or colors people
could not read. `tests/apply-club.py` sets up a made-up club on every pull
request and fails if FXE's name, coach, links or colors show anywhere in it.

Never type a club's name or coach into a screen. Swift reads `Club.name` and
`Club.coach` (`FXETennis/Resources/Club.swift`); the website reads `CLUB`
(`web/club.js`). Both files are written by the script.

**Before a second club goes live**, these still say FXE:

- The migrations put FXE's waivers, Zelle line and junior program names into
  every new database.
- `supabase/functions/_shared/cors.ts` lets only FXE's sites call the server
  functions. Another club's site could not save a card or delete an account.
- `supabase/functions/admin-reset-link/index.ts` sends people to FXE's reset page
  unless `RESET_PAGE_URL` is set.
- The words in the calendar feed, the Stripe charge line and three database functions.
- `.github/workflows/hosted-watch.yml` and `.github/workflows/backup.yml` watch
  and back up FXE only.
- The QR picture (`scripts/make-qr.swift`), and the privacy policy, which each
  club approves for itself.
- Which features a club has, and its rules (sign-up times, cancel cutoff, time zone).
