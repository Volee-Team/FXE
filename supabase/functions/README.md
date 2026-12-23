# Edge functions

Deno functions deployed to the Supabase project. Decision 0009 (payments)
owns the `stripe-*` functions (`stripe-payouts`, 2026-09-28, is the read-only
fourth: Tara's Payouts card); `review-submit` (2026-09-21) saves
Tara's review-page answers; `delete-account` (2026-09-21, decision 0013 §5)
removes the sign-in after `delete_my_account()` has scrubbed the personal
data; `push` (2026-09-23, decision 0008) delivers each notification row to
the recipient's phones through APNs; `admin-reset-link`
(2026-09-27, decision 0017) makes a one-time password-reset link Tara texts to
a member, with no email involved; `calendar-feed` (2026-09-28, decision
0029) serves a member's clinics as a subscribed calendar; `app-visit`
(2026-09-29, decision 0031) counts opens of the app link and QR scans.
`_shared/` holds what several of them import (`cors.ts`, `stripe.ts`,
`stripe-errors.ts`, `supabase.ts`) and is not a function.

The live Stripe keys and the APNs keys with the push vault secrets are set on
hosted: checklist A10, C2 and C3 hold their status.

## Secrets (never in the repo, the app, or a log)

Set on the dashboard's Edge Function Secrets page
(https://supabase.com/dashboard/project/amnaxvznkadkgzdxzegw/functions/secrets).
`supabase secrets set NAME=value` does the same, but typing a secret into a
terminal leaves it in the shell history, so the page is preferred. Secrets
reach the functions immediately; no redeploy. Alex's click-by-click steps
are `docs/for-alex.md` §1:

| Name | Who sets it | What it is |
|---|---|---|
| `STRIPE_SECRET_KEY` | Alex (test), Tara or Alex (live) | the RESTRICTED live key `rk_live_…` since 2026-10-14 (permissions below); `sk_test_…` locally and for a sandbox rehearsal |
| `STRIPE_WEBHOOK_SECRET` | Alex | `whsec_…` from the webhook endpoint Stripe creates for `…/functions/v1/stripe-webhook` |
| `STRIPE_PUBLISHABLE_KEY` | Alex | `pk_test_…` / `pk_live_…`; safe in a client, returned to the app by `stripe-setup-intent` |
| `APNS_KEY_ID` | Alex | the 10-character Key ID Apple shows next to the APNs key |
| `APNS_TEAM_ID` | Alex | the 10-character Team ID of the Apple account the key belongs to (Membership page): Volee LLC's account (`FBJXDTHTN4` since the App Transfer of 2026-11-11, checklist C2; the key is `42D24JXB54`) |
| `APNS_PRIVATE_KEY` | Alex | the whole contents of `AuthKey_<KEYID>.p8`, PEM markers included. Apple lets you download it once |
| `APNS_TOPIC` | Alex | the app's bundle id, `com.fxetennis.app` (kept through the transfer) |
| `APNS_HOST` | optional | unset means `https://api.push.apple.com` (TestFlight and App Store builds). `https://api.sandbox.push.apple.com` only for a build run from Xcode |
| `PUSH_WEBHOOK_SECRET` | Alex | any long random string (`openssl rand -hex 32`); the SAME value goes into the vault as `push_webhook_secret` |

`SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` are
injected by the platform.

The webhook endpoint in Stripe's dashboard sends only the events ticked on
it. Besides the five payment and refund events, `stripe-webhook` records
chargebacks from `charge.dispute.created`, `charge.dispute.updated` and
`charge.dispute.closed` (2026-09-28): tick those on the test endpoint and on
the live one, or no dispute ever reaches the app (checklist A12). And
`payment_method.detached` (2026-10-13): a card removed in the Stripe dashboard
clears the app's card summary, so the player is asked for a card again rather
than Tara charging one that is gone. And `refund.failed` (2026-12-23): Stripe
names that event, not `refund.updated`, for a refund that fails, sometimes days
after it succeeded; without it the app goes on saying the money went back. Ten
events in all.

The restricted live key, every permission and why (re-derived from every
Stripe call in these functions, 2026-10-04): **Write** Customers (create,
retrieve, update the default card, delete on account deletion), SetupIntents,
PaymentIntents (the off-session charge; retrieve for disputes and unheard
fees), Refunds (create, list, retrieve), Ephemeral keys (PaymentSheet); **Read** PaymentMethods (list,
retrieve), Charges (a dispute naming only its charge), Balance and Payouts
(`stripe-payouts`). Everything else None. A missing permission does not show
as an error: 401/403 are retried as pending (decision 0019), so rehearse the
switch with a sandbox restricted key carrying exactly these first (checklist
A10). `stripe-setup-intent` refuses while the secret and publishable keys are
different modes (`keyModesAgree`).

## The functions

| Function | Called by | Auth | Does |
|---|---|---|---|
| `stripe-setup-intent` | the iOS app, once per card | caller's JWT | refuses with 409 `card_consent_required` unless `card_consents` holds the caller's permission to the current words (decision 0015 §7), and 403 `account_deleted` for a deleted account; then creates or reuses the Stripe customer and returns a SetupIntent client secret + ephemeral key for PaymentSheet. A stored customer is checked first: one Stripe does not have (every sandbox customer after the live swap, or one deleted in the dashboard) is replaced, and its stale card summary cleared (2026-09-27) |
| `stripe-webhook` | Stripe | Stripe signature (`verify_jwt = false`) | records the card summary on `setup_intent.succeeded`, dated by the event, and only when the save is newer than the one on file (a late or repeated event changes nothing), and ledger outcomes on payment / refund events, each with the event's `livemode` (20260927200001). Since 2026-09-28, `charge.dispute.created` / `.updated` / `.closed` onto the fee whose PaymentIntent the dispute names (else its charge's, asked of Stripe; else, when no row has that PaymentIntent, the row its metadata names, a held charge Tara marked "Went through") through `stripe_record_dispute`, with what Stripe withdrew for it read from the dispute's balance transactions; an event older than the one recorded, a late update to a decided dispute, and a second dispute on a payment whose dispute was lost change nothing (the last is logged); a dispute on anything this app did not charge matches nothing, and a database error answers 500 so Stripe delivers the event again; on `payment_intent.payment_failed` it writes Stripe's sentence to `failure_reason` and its code to `failure_code` (`decline_code`, else `code`) for a `card_error` only, null for a request Stripe refused (20260928700001). A payment event that arrives before `stripe-charge` has stored the PaymentIntent id is attached to the row named in the PaymentIntent's `metadata.fxe_payment_id`, never to a refund row or a row that has another PaymentIntent; a `payment_failed` for a fee recorded as succeeded is checked with Stripe first: money Stripe took stays succeeded, a held charge Tara marked "Went through" that Stripe never took is failed and its Paid mark comes off, and no clear answer is a 500, so the event comes again; a refund that failed is never turned back by its old success (2026-09-27; before, it matched nothing, answered 200, and the charge sat in processing for good). Since 2026-11-14 (5fd1724) the match by id and the match by metadata are one UPDATE, so a store by `stripe-charge` landing between two statements can no longer make both miss. An event whose metadata names our row but records nothing answers 500 (`payment_not_recorded`, `refund_not_recorded`), and Stripe sends it again. `tests/stripe/run.sh` section 8b holds the store open while the event lands |
| `stripe-charge` | both admin surfaces, right after a ledger row is made pending: Tara's per-person **Charge** calls `admin_charge_player` first (decision 0037; `web/index.html` and `AdminRepository.chargePlayer`), Refund on the Money tab calls `admin_refund_payment`; neither RPC talks to Stripe | admin JWT, and `is_admin()` asked as the caller; CORS for the admin site (`_shared/cors.ts`: hosted answered its preflight with 405 until 2026-09-27, so the web could not reach it) | turns the `pending` ledger rows, 25 at a time until none are left, Stripe stops answering or a minute has passed, into one PaymentIntent (off-session, naming the saved card explicitly: the customer's default payment method, else their first card, because a PaymentIntent does not fall back to `invoice_settings`) or Refund each, with an idempotency key per row, storing Stripe's `livemode`, and recording a fee Stripe took on the spot without waiting for the webhook; safe to call again for the rest. When a call throws (`_shared/stripe-errors.ts`, 2026-09-27): a decline, a request Stripe refused, or our own refusal (`no_card_on_file`, `account_deleted`) is `failed`; anything that may have reached Stripe (dropped connection, timeout, 5xx, 429, a refused key) goes back to `pending` and is repeated under the same key, which Stripe answers with the first result; an `idempotency_error`, or a retry more than 23 hours after the row was made, is held in processing with that reason for a person. Each call first sweeps rows left in processing without a Stripe id for over 5 minutes (a call that died) back to pending, and asks Stripe about a fee still in processing 10 minutes after its PaymentIntent was stored (a webhook that never came; a canceled one is failed, and one odd answer skips only its row). A customer Stripe does not have fails the row as `no_card_on_file` and clears the stale card, so the app asks again; a deleted account is never charged; a junior fee whose sign-up or drop-in was canceled is canceled if it was never tried, and held for Tara if it was (2026-12-23) |
| `stripe-payouts` | the web admin's Money tab, the Payouts card (2026-09-28) | admin JWT, and `is_admin()` asked as the caller; CORS for the admin site (`_shared/cors.ts`) | read-only: `balance.retrieve()` and `payouts.list({ limit: 10 })` into `{ livemode, available, pending, next_payout, recent }`, each payout cut to `amount`, `currency`, `arrival_date` (the bank day as `YYYY-MM-DD`: Stripe sends midnight UTC, which a New York browser would show as the evening before) and `status`; never its bank account, description or id, and never Stripe's error text (an authentication error quotes the end of the key). 401 signed out, 403 for a member (before Stripe is asked), 503 `stripe_not_configured`, 502 `stripe_unavailable` |
| `review-submit` | `web/review.html?t=<token>`, Tara's review page | the token in the body or query, checked against `review_links` (`verify_jwt = false`: she has no account) | `POST {token, page_version, answers}` upserts one jsonb blob per (link, page version) into `review_responses` and returns `{saved_at}`; `GET ?token=&page_version=` returns `{answers, saved_at}` so she can continue on another device; unknown or revoked token is 404, answers over 200 KB or not an object is 400. Uses `_shared/supabase.ts`, not the Stripe module. No rate limiting |
| `push` | the database: trigger `push_on_notification` posts `{notification_id}` through pg_net on every insert into `notifications` (migration 20260923000001) | `X-Push-Secret` header equal to `PUSH_WEBHOOK_SECRET` (`verify_jwt = false`: the database has no JWT) | loads the row and the account's `devices`, signs an ES256 provider token (cached 50 minutes), `POST /3/device/<token>` per device with the row's `body` verbatim and the unread count as the badge. Writes `delivered_at` on any 200, else `delivery_error` (`no_device`, `apns_not_configured`, or Apple's reason). Deletes a token Apple answers 410 or `BadDeviceToken` for. No answer, a 429, a 5xx or an expired provider token is tried twice more, to that phone only, after 0.5 and 1.5 seconds; nothing retries after that (pg_net does not). A call claims the row first (`sending-<time>` in `delivery_error`, ignored after 5 minutes), so a delivered row, or one another call is sending, is skipped |
| `admin-reset-link` | the web admin, Players → Reset link | caller's JWT, and `is_admin()` asked as the caller; CORS for the admin site (`_shared/cors.ts`) | `POST {player_id}`: 409 for a deleted account, 403 `admin_target` for an admin account (a leaked link would be an admin session); `auth.admin.generateLink({type: "recovery"})` (sends no email), checks the token's sign-in is that account (`identity_mismatch`), records a row in `reset_links_issued`, then returns `RESET_PAGE_URL#token_hash=…&type=recovery` (the fragment reaches no server log). The page exchanges it with `verifyOtp`; it works once, within `mailer_otp_exp`. Harness: `tests/reset/run.sh` |
| `calendar-feed` | Apple's Calendar, Google or Outlook, re-reading a subscription made from Profile → Subscribe in Calendar (decision 0029) | the token in the URL, checked against `calendar_feeds` (`verify_jwt = false`: a calendar app sends nothing but the URL) | `GET ?t=<token>`: `calendar_feed_events` as service_role (five columns), turned into iCalendar by `calendar-feed/ics.ts`: `text/calendar; charset=utf-8`, CRLF, folded at 75 octets, text escaped, UTC times, `X-WR-CALNAME:FXE Tennis`, refresh hints of one hour, one VEVENT per You're In! (CONFIRMED) or Response Needed (TENTATIVE, "(Response Needed)") registration; never LOCATION, URL or DESCRIPTION. A malformed, unknown, reset-away or deleted account's token is 404 with an empty body (which is how `hosted-smoke.sh` tells it from "not deployed"); HEAD as GET without a body; anything else 405. The token is never logged. Harness: `tests/calendar/run.sh` |
| `delete-account` | the iOS app, Delete my account | caller's JWT | calls `delete_my_account()` (blanks name, phone, email, level note and card summary; keeps registrations, payments and Tara's notes), then deletes the Stripe customer (`customers.del`: the saved card goes, past payments stay in Stripe) and clears its id, then soft-deletes the auth user through Supabase's admin API. A customer Stripe no longer has counts as deleted; any other Stripe failure answers 502 `stripe_delete_failed` before the sign-in is touched, so a retry finishes the job. An account with no profile row (`account_not_found`) has nothing to scrub and still loses its sign-in. Answers `{deleted, stripe: deleted/already_gone/none}`. Admins are refused by the RPC. Never writes the auth schema in SQL |
| `app-visit` | `web/app/index.html`, the page the QR code and the app link open, as a beacon (decision 0031) | none (`verify_jwt = false`: a scan comes from a phone with no account); CORS `*`, its own headers | `POST {via: "qr" \| "link"}` calls `record_app_link_visit` as service_role, which keeps only the New York day and that word; anything but `qr` counts as `link`. Reads and stores nothing about the visitor (no IP, no user agent). 204, 500 on a database error, 405 for anything but POST and OPTIONS. Tara reads the counts through `admin_app_link_visits` beside her QR link |
| `clinic-photo-upload` | Tara's app or the web admin, adding a photo to a clinic's message board (20261202000001) | caller's JWT, and `is_admin()` asked as the caller; CORS for the admin site (`_shared/cors.ts`) | `POST <jpeg bytes>?clinic_id=<uuid>`: the clinic must exist (404 `no_such_clinic`, 400 `bad_clinic`); the body is read as a stream and refused at the first byte past 2 MB, with or without a Content-Length (`body.ts`, 413); it must be a JPEG, FF D8 to FF D9, made only of allowed markers (`jpeg.ts`, an allowlist: SOI, SOF0-3/5-7/9-11/13-15, DHT, DAC, DQT, DNL, DRI, SOS and its scan data, RST0-7, TEM, EOI, and an APP0 only when it is the plain 16-byte JFIF header); any other APP0, APP1-15 (EXIF GPS, XMP, ICC, MPF), COM and everything after the first EOI are dropped; any other marker, or a segment longer than the file, is 415 `not_jpeg`; then at most 1 MB (413 `too_large`); written into one buffer the size of the input, then with the service role to `<clinic id, lower case>/<uuid>.jpg`, never over an object; returns `{path}` for `send_clinic_message`. No client role can write the bucket any other way. Harness: `tests/photos/run.sh`; `tests/photos/jpeg.test.ts`, `tests/photos/body.test.ts` |
| `clinic-photo-purge` | the nightly retention job in `.github/workflows/backup.yml` | `Authorization: Bearer <PHOTO_PURGE_TOKEN>`, compared in constant time with the function secret `PHOTO_PURGE_TOKEN`; unset or empty refuses everyone (`verify_jwt = false`: the token is not a JWT). Not the service role key, which never leaves the platform; the injected service role is used only inside | removes, through the Storage API, every photo `expired_clinic_photos()` names (its clinic ended more than 90 days ago), 100 at a time; the message and its `photo_paths` stay so the apps can show the photo was removed. `{removed}`; 401, 405, 500. Harness: `tests/photos/run.sh` (f) |

The database never talks to Stripe; the app never holds a key that can move
money; the only writer of ledger status is the webhook (plus `stripe-charge`
moving pending → processing, recording what Stripe answered on the spot or,
for a webhook that never came, when asked, and returning a row to pending when
a call may have reached Stripe; plus `cancel_clinic`,
which cancels a canceled clinic's charges not yet sent (20261013000001),
`admin_resolve_held_payment` (Tara's Went through / Did not go through) and
the one-off `stripe_cutover_to_live()` below).

## Switching Stripe from the sandbox to live money

**Hosted is written by migration, never by hand (decision 0019 §2, CLAUDE.md).**
The SQL lines below say what the two migrations contain; they are not to be
pasted into the SQL editor. The cutover migration's PR also changes
`supabase/seed.sql` to put the pre-live state back locally and in CI (backlog).

Every Stripe customer and saved card made with the test key is invisible to
the live key ("No such customer ... exists in test mode"). Left alone, every
tester would still show `•••• 4242`, pass the card requirement, and fail at
the first real charge; and sandbox "income" would sit in the board report.
`public.stripe_cutover_to_live()` (migration 20260927200001) is the data half
of the swap. It refuses a second run (`already_live`) and any run after a live
payment exists (`live_payments_exist`). Since 2026-10-13 it runs through a
migration, like every other write to hosted, never by hand in the SQL editor
(a hand run would make that migration fail with `already_live` and block every
later `db push` until repaired). Two migrations carry the go-live, in this
order (checklist A10, then A9): `20261014000004_go_live_cutover.sql` and
`20261014000005_payments_on.sql`, pushed together on 2026-10-14 once the live
keys were in:

1. Payments are already off (`payments_enabled` is `'false'` on hosted until
   step 4), so no card sheet or card step can open while the keys change.
2. Swap `STRIPE_SECRET_KEY`, `STRIPE_PUBLISHABLE_KEY` and `STRIPE_WEBHOOK_SECRET`
   to the live values, with the webhook endpoint made in live mode (nine
   events, `docs/for-alex.md` §1b).
3. `db push` the cutover migration. It answers
   `accounts_cleared, payments_canceled, payments_marked_test, live_since`:
   every account's Stripe customer and card summary cleared (the card step
   then asks everyone), every ledger row still pending or processing canceled
   (`live_cutover`), every row whose mode was never recorded marked test mode,
   and `app_settings.stripe_live_since` written, after which the Money tab's
   card list hides test rows. The board report never counts them either way.
4. After Alex's go: `db push` the payments-on migration, which sets `payments_enabled` and
   `payments_enabled_at` together and refuses to run before the cutover.
   Never `payments_enabled` alone: with no switch-on moment nothing is ever
   owed and every Charge is refused (`clinic_before_payments`).

`supabase/seed.sql` puts both back locally and in CI after every reset, since
a migration replays everywhere (`tests/sql/golive_state.sql`).

The functions also heal on their own if step 3 is late: a customer the live key
cannot find is treated as none by `stripe-setup-intent` (a new one) and by
`stripe-charge` (the row fails as `no_card_on_file`, the stale card is
cleared). `tests/stripe/run.sh` section 13 runs the cutover end to end;
`tests/sql/stripe_live_cutover.sql` pins it rule by rule.

## Called from a browser: CORS

The web admin (`fxe-tennis-admin.vercel.app`) calls `review-submit`,
`stripe-charge`, `admin-reset-link` and `stripe-payouts` from the browser, a different origin
from `<project>.supabase.co`, so the browser sends a preflight first. Hosted's
gateway does not answer it for a function: the function must, or the browser
refuses the call. The local gateway does answer it, so a function without CORS
passes every local test and fails in production. `_shared/cors.ts` is the one
place for it; `scripts/hosted-smoke.sh` sends the preflight to each of the
four on every PR. Functions called only by the iOS app, Stripe or the
database need none.

## Run locally

```bash
supabase start
supabase functions serve            # serves them all on :54321/functions/v1/
stripe listen --forward-to localhost:54321/functions/v1/stripe-webhook
```

`stripe listen` prints the `whsec_…` for local use. With `STRIPE_SECRET_KEY`
unset the functions load and refuse unauthenticated calls but every Stripe
call fails, which is the state on a laptop with no keys in its env file.

## Deploy

```bash
supabase functions deploy stripe-setup-intent
supabase functions deploy stripe-webhook --no-verify-jwt
supabase functions deploy stripe-charge
supabase functions deploy stripe-payouts
supabase functions deploy review-submit --no-verify-jwt
supabase functions deploy delete-account
supabase functions deploy push --no-verify-jwt
supabase functions deploy admin-reset-link
supabase functions deploy calendar-feed --no-verify-jwt
supabase functions deploy app-visit --no-verify-jwt
supabase functions deploy clinic-photo-upload
supabase functions deploy clinic-photo-purge --no-verify-jwt
```

`clinic-photo-purge` needs one random value in two places, made once:

```bash
TOKEN=$(openssl rand -hex 32)
supabase secrets set PHOTO_PURGE_TOKEN="$TOKEN"            # the function's secret
gh secret set PHOTO_PURGE_TOKEN --body "$TOKEN"            # the nightly job's (Actions) secret
```

The same `$TOKEN` goes in both, and nowhere else. Until the Actions secret is
set, the nightly job fails once the function is deployed, so it cannot
quietly never run.

`supabase/config.toml` carries the same `verify_jwt` setting per function;
`supabase functions list` shows what is deployed on hosted.

## Testing without a Stripe account

`tests/stripe/run.sh` drives the whole pipeline against
[stripe-mock](https://github.com/stripe/stripe-mock), Stripe's own mock server:
SetupIntent → signed webhook writes the card summary → Tara's charge goes
pending → processing → succeeded and marks the registration paid → refund
unmarks it → a decline lands as failed with the reason and Stripe's decline code → unsigned or
wrongly signed webhooks change nothing. Since 2026-09-27 also: livemode on
every row and test money kept out of the Paid flag and the board report; the
early webhook; the stuck-row sweep; a dropped connection retried as the same
row (it stops and restarts the mock container, `STRIPE_MOCK_CONTAINER`,
default `stripe-mock`; set it empty to skip when the mock is the Homebrew
binary); a customer Stripe does not have; a deleted account; `delete-account`
and Stripe; the live cutover end to end. Since 2026-09-28 also `stripe-payouts`
(an admin gets the balance and four fields per payout, a member 403, signed
out 401) and disputes (the right row and nothing else, a replay and a late
update changing nothing, a dispute on another sale recording nothing). Since 2026-12-23 also
junior fees (section 15b): a session fee and a drop-in from Tara's Charge to
paid, a second tap, a decline, refund and new price, a canceled session. Its last check runs
`deno test tests/stripe/`, which needs no Docker: `errors.test.ts` pins the
error rule with the Stripe SDK's own error objects (declines, timeouts, 5xx,
idempotency errors: none of which stripe-mock can produce), and
`functions.test.ts` runs the real functions over `fake-backend.ts`, an
in-memory PostgREST and Stripe, for a charge taken on the spot, a lost reply
and a late or repeated event. Same PASS/FAIL lines as the probes.
CI runs it on every PR ("Stripe pipeline (mocked)").

```bash
docker run -d --name stripe-mock --network supabase_network_FXE-Tennis stripe/stripe-mock
bash tests/stripe/make-env.sh > /tmp/mock.env
supabase functions serve --env-file /tmp/mock.env   # another shell
bash tests/stripe/run.sh
```

On a Mac where the image will not pull (Docker Hub hung for an hour on
2026-09-12), run the binary on the host instead and point the functions at
`host.docker.internal`:

```bash
brew install stripe/stripe-mock/stripe-mock && stripe-mock -http-port 12111 &
bash tests/stripe/make-env.sh host.docker.internal > /tmp/mock.env
supabase functions serve --env-file /tmp/mock.env
STRIPE_MOCK_CONTAINER= bash tests/stripe/run.sh     # no container to stop: the retry check is skipped
```

A customer that Stripe "does not have" is played by an id with a `/` in it:
the SDK encodes it into the URL path, and stripe-mock answers 404 to a path
it does not know, the same status Stripe gives for "No such customer". The
functions treat any 404 on the customer (or `resource_missing`) as gone.

`make-env.sh` invents the secret key each run (stripe-mock takes any
`sk_test_` plus letters and digits) so no key-shaped string is ever in the
repo: GitHub's push protection refused the first draft, which carried Stripe's
public example key, and that refusal was the right call. `STRIPE_API_HOST`
is honoured by `_shared/stripe.ts` only when set; hosted never sets it. What the
mock cannot prove: Stripe's real decisions (3-D Secure, declines, real ids).
In particular `stripe-charge`'s synchronous decline branch has never seen a
real `decline_code`: stripe-mock's errors carry neither `code` nor
`decline_code`, so the harness proves the webhook's code path, and
`tests/stripe/errors.test.ts` proves only how the SDK's own error objects are
read (2026-09-27), not what Stripe really sends. That needs the test keys and
a test card, the same script with `stripe listen --forward-to` for the
webhooks.


## Testing without Apple

`tests/push/run.sh` drives push delivery end to end against
`tests/push/mock-apns.ts`, a small Deno server that answers the way APNs
documents it does, keyed on the device token's prefix (`good…` 200, `gone…`
410 Unregistered, `bad…` 400 BadDeviceToken, `busy…` 503 once then 200,
`down…` 503 always). It verifies every provider
token's ES256 signature against the key `make-env.sh` generated for that run,
so a wrongly signed JWT fails here instead of on the first real invitation.
Checks: the secret header, unknown rows, no device, one good device (headers,
verbatim body, badge), pruning of gone and bad tokens, idempotency, a player
unable to read the audit columns through PostgREST, the trigger doing nothing
without vault secrets, and, with them, the trigger delivering through pg_net
with nobody calling the function by hand. CI runs it on every PR ("Push
pipeline (mocked)").

```bash
bash tests/push/make-env.sh > /tmp/push.env
deno run --allow-net --allow-read --allow-write tests/push/mock-apns.ts /tmp/push.env /tmp/mock-apns.json &
supabase functions serve --env-file /tmp/push.env &
bash tests/push/run.sh /tmp/push.env /tmp/mock-apns.json
```

On a Mac the edge runtime reaches the mock at `host.docker.internal` (the
default); CI passes the docker network's gateway address instead. The key is
a throwaway P-256 key generated each run in the same PKCS#8 shape as Apple's
`.p8`; nothing key-shaped is committed. What the mock cannot prove: that Apple
accepts the real key, team and topic over HTTP/2, and that a real device
token reaches a real lock screen.

## Setting up the APNs key

The procedure, kept for the next key rotation. The key in use since
2026-11-11 is Volee LLC's (`42D24JXB54`, team `FBJXDTHTN4`, checklist C2);
its secrets and vault entries are set on hosted.

1. **Create the key.** developer.apple.com → Certificates, Identifiers &
   Profiles → Keys → +, tick Apple Push Notifications service (APNs), pick
   Sandbox & Production. Download `AuthKey_<KEYID>.p8` (Apple offers it
   once; keep it in the password manager, never the repo). Note the Key ID
   and the Team ID.
2. **Set the function's secrets:**
   ```bash
   supabase secrets set APNS_KEY_ID=<KEYID> APNS_TEAM_ID=<TEAMID> APNS_TOPIC=com.fxetennis.app
   supabase secrets set APNS_PRIVATE_KEY="$(cat AuthKey_<KEYID>.p8)"
   supabase secrets set PUSH_WEBHOOK_SECRET=$(openssl rand -hex 32)   # keep this value for step 4
   ```
3. **Deploy:** `supabase functions deploy push --no-verify-jwt`.
4. **Tell the database where to post**, once, in the hosted SQL editor:
   ```sql
   select vault.create_secret('https://amnaxvznkadkgzdxzegw.supabase.co/functions/v1/push', 'push_function_url');
   select vault.create_secret('<the PUSH_WEBHOOK_SECRET value from step 2>', 'push_webhook_secret');
   ```
   Until both exist the trigger does nothing, which is why the migration is
   safe to push before any of this.
5. **One real invitation on a real phone**, Alex's (decision 0008: the first
   real push goes to Alex, not Tara): install the TestFlight build, allow
   notifications, have Tara's account invite Alex's player from a Player
   Pool, and watch the lock screen. Then
   `select delivered_at, delivery_error from notifications order by created_at desc limit 5;`
   in the SQL editor says whether Apple took it, and if not, why.
