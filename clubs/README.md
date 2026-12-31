# One folder per club

Everything that belongs to one club is in its folder here. The code is the same
for every club, and there is one repo (decision 0074). The repo itself always
holds FXE's files, so the tests run once and every club ships the tested code.

| In the folder | What it is |
|---|---|
| `club.json` | name, coach, contact, links, app id, six colors, and which features are on |
| `logo.png` or `logo.webp` | the mark on a square of the club's main color, 1024 by 1024 or larger |
| `backdrop.jpg` | the court photo behind the screens |

Set up a club:

1. Copy `clubs/fxe` to `clubs/<club>` and put in the club's own values and pictures.
2. `python3 scripts/apply-club.py <club> --to <new folder>` makes a copy that is
   ready to build, with that club's name, colors and logo. It needs Pillow.
3. Build the app and deploy the website from that copy. To update a club, make a
   new copy from the latest code.

4. Make the coach the first admin. Nobody becomes one by signing up, because
   sign-up does not prove an email is yours. The coach creates an account and
   tells you, by phone or in person, that they are in. "Already registered" means
   somebody else took the address: stop and delete that account first. Then find
   their id in Supabase, Authentication, Users, and run this in the SQL editor:

   ```sql
   begin;
   alter table public.accounts disable trigger guard_account_privilege_columns;
   update public.accounts set role = 'admin' where id = '<account id>' and deleted_at is null;
   alter table public.accounts enable trigger guard_account_privilege_columns;
   commit;
   select first_name, last_name, email, role from public.accounts where role = 'admin';
   ```

   The coach must be the only row it shows. No row means nothing changed: the id is
   wrong, or they have not finished their profile in the app yet.

Choose the features before the club opens. Off hides the screens; the server
still answers, so it is not a lock. Do not switch `juniors` off once the club has
a child or a juniors clinic: a parent could no longer open a booking on the
website, and a juniors clinic would not save.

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
- The rules a club has (sign-up times, cancel cutoff, time zone).
