# Launch checklist: the single source of truth for what is left

**Launched.** The launch party was Friday 2026-11-06 (decision 0024); members book and pay in the app every day (State today). What is left is the after-launch path in section 0.

How this file works, so it can be trusted:

1. **If something is left to do before launch, it is a row here, and only
   here.** Other files hold the detail a row links to: `docs/for-alex.md`
   (click-by-click steps for Alex's rows), `docs/questions-for-tara.md` (the
   questions' wording), `docs/backlog.md` (bugs that do not block launch).
   The "State today" block below replaced `docs/archive/whats-next.md` on
   2026-10-12. (Alex, 2026-09-27: *"i like having one thing to totally
   trust"*.)
2. **Status words live in four files only** (Alex, 2026-10-12: *"we have
   tons of docs and some are becoming outdated and we need a SOLID system
   and ASOT to stick to"*): this file for work (LATER included),
   `docs/backlog.md` for bugs, `docs/questions-for-tara.md` for questions,
   `docs/decisions/README.md` for decisions. Every other doc points at a row
   ID ("see C3") instead of saying DONE, OPEN, built or pending itself.
   Retired snapshots live in `docs/archive/` with a banner naming the live
   source.
3. **Every row has an owner and a status.** Owner in brackets: [Alex],
   [Tara], [Kat], [John], [me] for the model, [Apple], [Stripe]. Status starts
   with one word: **DONE** (with the date and the evidence), **OPEN**,
   **BLOCKED** (on what), **DECIDE** (whose call), or **LATER** (after launch).
4. **A status is re-derived by command, never copied forward.** Last full
   re-derivation: **2026-12-23**, by the model, each check named in the row
   (`scripts/live-status.sh`, `scripts/hosted-read.sh`, `gh`, `git`, Apple's
   public lookup, the live pages); the rows no command can read are listed
   under "What the 2026-12-23 pass could not read", before section F. Before
   that 2026-12-06 (with three read-only reviewers in parallel), 2026-11-14 (by the model, with four read-only doc reviewers), 2026-11-12, 2026-10-21 (four read-only
   reviewers in parallel) and 2026-09-28. Re-derived
   again on 2026-10-12 (by `git`, the code and Alex's reports, each named in
   the row): the State today block, A7, A9, A10, A13, A14, C3, C8, C10, C11,
   C13, D1, D4, D6, D14, G2, G7, G8, H8, I2, I3, I9 and section E.
5. **Machines keep it honest.** In CI: `scripts/check-launch-checklist.sh`
   (an owner and a status word on every row, a date on every DONE, no row
   past its due date, `docs/for-alex.md` points only at real rows; the two
   date rules only warn on a pull request since 2026-12-21 and fail in the
   daily `.github/workflows/doc-dates.yml`, which keeps one "Doc dates
   overdue" issue current);
   `scripts/check-doc-status.sh` (no old build, merged branch or forbidden
   instruction in a live doc); `scripts/check-doc-registry.sh` (every doc is
   registered in `CLAUDE.md` or archived with its banner);
   `scripts/check-doc-claims.sh` (counts, and no question a decision answered
   still open).

---

## State today (re-derived 2026-12-27)

- **Code:** `main` is `36890f7` (2026-12-27, PR #228: a child who needs Tara's
  approval signs up first and she answers after, decision 0073). Merged since
  2026-12-23 too: #225 (app 1.1.3), #229 (say what you are on) and #233 (the
  hourly production watch). Open: this branch (#227's grants, decision 0072
  and app 1.1.4 as one; merged since), #213 and #214
  (Dependabot), #147 (closed by this branch) and #149 (draft, dead code)
  (`gh pr list`, 2026-12-27). #235 (faster checks, faster Money tab)
  merged 2026-12-31 (`aa9b580`); its migration `20261229000001` went to hosted
  that day (`docs/changelog/2026-12-27-faster-money-and-checks.md`).
- **At Apple:** FXE Tennis is on **Volee LLC's** account (team `FBJXDTHTN4`)
  since 2026-11-11 (C12). **1.1.4** (build 28, tag `v1.1.4-28`) released
  2026-12-29, after 1.1.2 on 2026-12-17 and 1.1.1 on 2026-12-09
  (C14). **1.1.5** (build 29, tag `v1.1.5-29`) was submitted for review
  2027-01-01 (John). 10 ratings, and the listing says Waitlist (Apple's public lookup,
  2026-12-30).
- **Hosted:** every migration on `main` applied and paired, newest
  `20261226000002` (`supabase migration list --linked`, 2026-12-27 19:27). #221's
  four went out that day: courts (`courts_live` is false), John an admin,
  drop-ins (decision 0070) and one account per push token (452 device rows
  became 449, no token on two accounts). **Payments live** since 2026-10-14: 1033 charges
  succeeded, 3 refunds, 3 failed, none stuck at Processing; 503 member
  accounts, 368 with a saved card. Push: 2246 of 2450 delivered in 14 days
  (204 failed, all no device), 454 devices (`scripts/live-status.sh`). 14
  clinics published 2026-12-27 to 2027-01-01, 8 drafts. **Juniors are open:**
  14 sessions published, first class 2026-12-28, 26 children in, none waiting, 27
  drop-ins (18 approved, 9 declined); no junior fee charged yet; Elite Mondays
  and Wednesdays entered by Tara, who canceled two mini camps on 2026-12-27 (`scripts/hosted-read.sh`). The double-105 rule and the
  level check are both off (J3).
- **Tests:** 106 SQL probes plus 42 shell probes, 671 unit tests, 50
  XCUITests, 348 browser tests, 156 migrations (`scripts/check-doc-claims.sh`,
  derived 2026-12-23 with #221 and #223 in the tree; `main` alone, without
  those two, was green on its last run: 2715 checks in its SQL probes, run
  51227192269). The UI suite runs on GitHub against `fxe-ci` on every PR that touches
  the app (section F).
- **Waiting on others:** Tara: the open questions in
  `docs/questions-for-tara.md` (adult ones from 101 to 172; juniors 168 to
  170, 173, 177 to 179, 184, 187, 195, 196, 208; courts 197 to 207; 210 from the
  2026-12-23 audit), and the first Elite day (J10). Alex: his backup
  key for the restore drill (D4). Alex and Tara: the terms behind courts and
  the pool (J6).

---

## 0. The critical path now (after launch)

The party has passed and the app is in daily use, so this is the order the
next work unblocks in. Each item is a row; this list adds nothing of its
own. Re-derived 2026-12-23.

1. **The first junior classes** (J5): 2026-12-28. The first junior fee will
   be the first of its kind on hosted. The Stripe harness charges and refunds
   junior sign-ups and drop-ins since 2026-12-23; what no test can show is
   the first real card. [John]
2. **Elite days** (J10): the week of 2027-01-04, so members' sign-up would
   open Thursday 2026-12-31. None is entered on hosted. [Tara]
3. **The restore drill** (D4): done 2026-12-27, next due 2027-01-27. [me]
4. **PR #221, then #223**: four migrations, then the next app version, which
   carries the app's half (J12). [John]
5. **Money stays right.** None stuck at Processing, 1033 charges succeeded
   (J1); the look-up for a charge Stripe never answered (J2) is LATER. Dispute
   emails in Tara's own Stripe login (A14). [Tara]
6. **The level check** (J3): off since 2026-11-30 at Tara's request. Players
   set their own rating since 2026-12-04, so switching it on lets a player
   raise their own rating past it. [Tara]
7. **Court reservations and the pool** (J6, J12): the server and Tara's Courts
   tab are in #221, switched off. From the 2026-11-30 call: courts by about
   2027-01-15, the pool in February or March; the money and ownership terms
   are still to agree. [Alex]+[Tara]
8. **Tara's 11/12 list** (J7): all released except photos on the message
   board, whose server is live with no screen yet. [John]
9. **Tara's email to members** (G8). She has sent messages to everyone from
   the app since 2026-12-10. [Tara]

The path to the party (2026-11-06), as it finished: 1.0.0 approved 2026-10-27
and released 2026-10-28 (C14); payments live 2026-10-14 (A9, A10); push on a
real lock screen 2026-11-05 (C3); the move to the LLC 2026-11-11 (C1, C12);
decision 0041's 1-hour offers overtaken by Move In (0047); Supabase Pro
from 2026-11-13 (D3).

---
## A. Payments

| ID | Item | Owner | Status |
|---|---|---|---|
| A1 | Stripe sandbox keys in Supabase's Edge Function secrets | [Alex] | **DONE 2026-09-27** (sandbox). Replaced by live keys 2026-10-14 (A10): the secrets API shows `STRIPE_SECRET_KEY`, `STRIPE_PUBLISHABLE_KEY` and `STRIPE_WEBHOOK_SECRET` updated 2026-10-14T23:20 UTC, unchanged 2026-12-23 (`scripts/live-status.sh`) |
| A2 | End-to-end payment test on the real app in Stripe's sandbox, Alex's own account (`docs/stripe-e2e-test.md`, eight rows) | [Alex]+[me] | **LATER**: overtaken on 2026-10-14 by the real thing (A10: a live card saved, a $23 charge and its refund on Alex's account); it returns with A13 if the Stripe code changes |
| A3 | Tara's payment-policy answers | [Tara] | **DONE 2026-09-21** (decisions 0012, 0013) |
| A4 | Her policy in the code: no courtesy, 3 hours, no-shows, her one tap per clinic, card required, card permission | [me] | **DONE 2026-09-26** (20260916000001, 20260921000001, 20260926000001; probes `cancellation_policy`, `late_cancellation`, `card_consent`) |
| A5 | Refund when she cancels a clinic | [me] | **DONE 2026-09-16**, moot: nothing is charged before a clinic ends (her answer 7) |
| A6 | Payment history for players: the Past section of My Clinics; Stripe email receipts not decided | [me] | **DONE 2026-10-21**: Past shipped 2026-09-21; no Stripe receipts by Tara's choice (question 86, "No receipts"); Stripe's successful-payment and refund emails both off (Alex 2026-10-21, `docs/live-facts.md`) |
| A7 | Stripe live mode: activate with Tara's business and bank details, typed into Stripe's own form only; move the account's ownership to Tara | [Alex]+[Tara] | **DONE 2026-10-04**: Tara owns the account (transferred 2026-10-03); the LLC's EIN replaced the SSN in Stripe's business details; Payments and Payouts both Active (Alex, 2026-10-04). Tara has no accountant, so the SSN-or-EIN question is closed (Alex, 2026-10-05). Single-member LLC, statement descriptor FXE TENNIS, Radar Lite, tax off. Watch her email for Stripe's follow-ups |
| A8 | Webhook destination for hosted, five events | [Alex] | **DONE 2026-09-27**, with A1 (sandbox). Live endpoint "FXE app" with nine events since 2026-10-14 (A10, `docs/live-facts.md`) |
| A12 | Three more webhook events for chargebacks (`charge.dispute.created`, `.updated`, `.closed`), on the test endpoint now and the live one later (decision 0021) | [Alex] | **DONE 2026-10-01** on the test endpoint, and on the live endpoint "FXE app" since 2026-10-14 (nine events, A10). Not yet seen working: no dispute on hosted (no `payments` row with `stripe_dispute_id` or `disputed_at`, `scripts/hosted-read.sh`, 2026-12-23) |
| A9 | Switch payments on (`payments_enabled` true **and `payments_enabled_at` = now(), in the same migration**, decision 0018: nothing that ends before that moment is ever owed or charged). From that moment nobody registers or accepts an invitation without a saved card (decision 0040) | [me] | **DONE** 2026-10-14: `20261014000005_payments_on` pushed to hosted after the cutover; Alex said go before Apple's review because build 7 already reads the publishable key from the server. Re-read 2026-12-23 (`scripts/live-status.sh`, `scripts/hosted-read.sh`): 1033 charges succeeded (1032 clinic fees, 1 late cancel), 3 refunds, 3 failed (the latest 2026-12-09), 0 waiting, none stuck at Processing; 358 of 494 members with a saved card |
| A10 | Live keys: a restricted key with only the permissions our code uses, a live webhook with the nine events (the ninth, `payment_method.detached`, since 2026-10-13), the three secrets swapped, and at the same moment the cutover that forgets every sandbox card so everyone adds a real one (`stripe_cutover_to_live`, `20260927200001`, built in PR #75, H2) | [me]+[Alex] | **DONE** 2026-10-14: restricted key "FXE app server", live webhook "FXE app" with nine events, three secrets set on hosted 2026-10-14 23:20 UTC, cutover `20261014000004` pushed (`stripe_live_since` set); a live `setup_intent.succeeded` wrote a card the same evening (`scripts/live-status.sh`, `docs/live-facts.md`) |
| A11 | **Real money at the party**: payments fully live at the party (2026-11-06; it was 2026-10-16 until Tara moved it) (Alex, 2026-09-27: *"yes we want it fully done"*; promo codes "prob not"). The fallback if the live switch (A13, A10, A9) is not done by **2026-11-04**: payments stay off for the party | [Alex]+[Tara] | **DONE** 2026-10-14: payments live three weeks before the 11-04 gate (A9, A10; `scripts/live-status.sh` 2026-10-17) |
| A13 | Rehearsal before the live switch: a restricted key in Stripe's **sandbox** carrying exactly the live key's permissions, and the model runs save a card, a charge after a clinic, a refund, a declined card and a 3-D Secure card against real Stripe test mode (a restricted key missing one permission makes saving a card fail silently; nothing has talked to real Stripe yet, only the mock). The gate for A10 | [Alex]+[me] | **LATER**: Alex skipped it on 2026-10-14 ("we dont rlly need to rehearse"); the real charge and refund on his own card stood in for it. `tests/stripe/rehearsal.sh` stays ready for a change to the Stripe code |
| A14 | Three Stripe settings on the live account: customer receipts off (Tara: "No receipts", question 86), payouts to her bank on a Daily schedule, dispute emails on in Tara's own login | [Alex]+[Tara] | **OPEN**: receipts off (successful-payment and refund emails, Alex 2026-10-21) and daily payouts to her bank (2026-10-16) both verified (`docs/live-facts.md`); dispute emails in Tara's own login not yet checked; steps in `docs/for-alex.md` §1c. Not readable by command, so not verified on 2026-12-23: the word stays |
## B. Stripe steps

One copy only: `docs/for-alex.md` §1 (done 2026-09-27; kept for live mode).
What Stripe takes: 2.9% + 30¢ per card charge. Apple takes nothing (decision
0009). Payouts to Tara's bank need live mode (A7).

## C. App Store and Apple

| ID | Item | Owner | Status |
|---|---|---|---|
| C1 | Apple Developer Program enrollment as FXE Tennis, LLC (Apple asked for the ID, employment verification and a business document on 2026-08-26; Tara sent them) | [Tara]/[Apple] | **DONE 2026-11-11**, by another road: Apple never approved the FXE Tennis, LLC enrollment (case 102990597020, enrollment L6R8KDC88Y). Since 2026-10-25 (Alex: *"volee just got an LLC acct approved, and for now were gonna have both volee and LLC under Volee's llc acct!"*) the plan was Volee's LLC account, and FXE moved there by App Transfer on 2026-11-11 (C12). The FXE Tennis, LLC enrollment is no longer needed |
| C2 | Bundle id, Team ID, App Store Connect record and APNs key under the LLC | [John] | **DONE 2026-11-11**: the App Transfer moved `com.fxetennis.app` and its App Store Connect record to Volee LLC (team `FBJXDTHTN4`); the LLC's APNs key `42D24JXB54` set on hosted the same day; in the last 2 days hosted delivered 110 of 123 notifications (12 `no_device`, 1 `TopicDisallowed` at the moment of the transfer; read-only query 2026-11-12). Build 18 is signed by the LLC (archive's application identifier `FBJXDTHTN4.com.fxetennis.app`) |
| C3 | Push notifications on the lock screen: sender, trigger and audit columns deployed 2026-09-23 (#61); the app's half (banner while open, tap opens the clinic, badge clears, Accept and Decline on the lock screen) merged in PR #75 (H5) | [me] | **DONE** 2026-11-05: Alex saw a test push on his iPhone ("Yes, got it"), sent straight through Apple with the new key `94698TDPGY` (HTTP 200 on both his devices; set on hosted 2026-11-06 01:14 UTC). Separately, the server's own path delivered its first two notifications after the key (`scripts/live-status.sh`: sent 50, delivered 2, failed 48, all 48 from before the key). Before it no push had ever been delivered: key `75U93U9VS6` of 2026-10-03 was not valid for production push (`BadEnvironmentKeyInToken`). A push from the server seen on a phone is still part of H8 Re-read 2026-11-12: 631 of 719 delivered in 14 days, 302 devices (`scripts/live-status.sh`) Re-read 2026-12-23: 3139 of 3405 delivered in 14 days, every failure `no_device`, 448 devices (`scripts/live-status.sh`) |
| C4 | Privacy manifest | [me] | **DONE 2026-12-03**: `FXETennis/Resources/PrivacyInfo.xcprivacy` in 1.1.0 (build 22) declares Name, Email, Phone, User ID, Payment Info, Other User Content, Crash Data, Performance Data, Purchase History and Other Data (a child's date of birth), and since 2026-12-31 Photos or Videos and Other Diagnostic Data, all linked to the account, none for tracking (`plutil -lint` OK, 2026-12-23). Whether App Store Connect's App Privacy says the same is a dashboard fact; the last word (2026-10-25) was that John had not found Purchase History |
| C5 | Delete my account in the app, history kept (guideline 5.1.1(v)) | [me] | **DONE 2026-09-21**; `delete-account` deployed the same day |
| C6 | Privacy policy at a public URL | [Tara] | **DONE 2026-09-27**: Tara approved it ("looks good"), contact fersctennispro@gmail.com; published at `https://fxe-tennis-admin.vercel.app/privacy.html` (verified by `deploy-web.sh`) and linked from Profile in the app (build 4) Re-read 2026-12-23: the page answers 200 |
| C7 | App Store listing: name, subtitle, description in Tara's words, screenshots, age rating, support URL, review notes with a test account | [Alex]+[me] | **DONE** 2026-10-21 (Alex: "he submitted before i saw this"): John filled the listing from `docs/for-alex.md` §4c and submitted. The description went as drafted; its approval tick and the support page's are still open in `docs/copy-review.md` (G4); a change is an edit in App Store Connect |
| C8 | TestFlight for testers: the group and the build it gets (the row was build 11, which was never uploaded) | [John] | **LATER** [John]: players install from the App Store (1.1.4 since 2026-12-29, C14), not TestFlight. The App Transfer of 2026-11-11 likely emptied the testers' list; set the group up again under the LLC only if TestFlight is wanted |
| C9 | Real-device pass: the two simulator flakes checked on an iPhone | [John]/[me] | **LATER** [John]: 448 devices run the app (`scripts/live-status.sh`, 2026-12-23) and no one has reported either flake; check on a real iPhone if one is |
| C10 | An annotated git tag at every TestFlight build and upload | [me]/[John] | **DONE 2026-12-03**: every App Store upload since 1.0.2 has an annotated tag: `v1.0.2`, `v1.0.3` (build 16), `v1.0.3-17`, `v1.0.3-18`, `v1.0.4-19`, `v1.0.5-20`, `v1.0.6-21` (uploaded, never submitted) and `v1.1.0-22` (`git cat-file -t` reads `tag` for each, 2026-12-06), and `v1.0.0` on `2f5888d`. 1.0.1's builds 13 and 14 have none. Earlier: `v0.1.0-rc4` to `rc12` Re-read 2026-12-23: `v1.1.2-25` is annotated, but `v1.1.1-23` and `v1.1.1-24` are lightweight tags (`git cat-file -t` reads `commit`): they mark the right commits and carry no message. The rule slipped twice; the next tag needs `git tag -a` |
| C11 | External TestFlight on John's account with a public link, through Apple's beta review, with no testers invited until the soft launch (G7) | [Alex]/[John] | **LATER**: not needed: the QR link and the website send people to the App Store listing (I6; `web/app/target.js` and the live `/app/target.js`, 2026-11-12) |
| C12 | Move the app to Volee's LLC developer account (approved 2026-10-25; was the FXE Tennis LLC, C1): App Transfer of `com.fxetennis.app` from John's account (possible once it has an App Store release, C14), then the LLC's APNs key on hosted | [John] | **DONE 2026-11-11**: John transferred FXE to Volee LLC's developer account (team `FBJXDTHTN4`); push moved to the LLC's key the same day (C2); build 18 is the first LLC-signed build. Left: TestFlight testers, if wanted (C8) |
| C13 | How Apple's reviewer signs in: one real account called App Review, made through the app's own sign-up with an address Alex controls, left out of the board report; while keys are sandbox the review notes give Stripe's 4242 test card | [John] | **DONE 2026-11-12**: John signed in with the login in App Store Connect's App Review Information while 1.0.3 was in review ("it worked"). The first reviewer account, made 2026-10-20 through the TestFlight app, was deleted 2026-10-21 18:30 UTC (read-only query, 2026-11-12); the review notes hold a working one |
| C14 | **App Store release, build 12, on John's account** (decision 0042): PR #97 merged green, tag `v0.1.0-rc12`, John uploads and submits version 1.0.0 with the review account (C13) and the listing (C7); Tara has the next week's clinics published so the reviewer sees some | [me]+[John]+[Alex] | **DONE** 2026-10-28: Apple approved 1.0.0 on 2026-10-27 (its email, forwarded by Kat to the group text) and it was released 2026-10-28 (`curl "https://itunes.apple.com/lookup?bundleId=com.fxetennis.app"`: version 1.0.0, releaseDate 2026-10-28, 2026-10-30); Tara found it in App Store search on 2026-10-29 (group text). Left from this row: the `v1.0.0` tag (C10) Since then: 1.0.2 released 2026-11-07 (Apple's lookup, seller Volee LLC, 2026-11-12); 1.0.3 build 18 submitted 2026-11-12 and released 2026-11-13 (Apple's lookup 2026-11-14: 1.0.3, seller Volee LLC) 1.0.4 (build 19) released 2026-11-18 and 1.0.5 (build 20) 2026-12-02 (`docs/live-facts.md`); **1.1** (build 22, the juniors release) released 2026-12-05 (Apple's lookup 2026-12-06); 1.1.1 (build 24) 2026-12-09; **1.1.2** (build 25) released 2026-12-17 (Apple's lookup 2026-12-23: version 1.1.2, seller Volee LLC, 10 ratings); **1.1.4** (build 28) released 2026-12-29 (Apple's lookup 2026-12-30) |
## D. Backend and operations

| ID | Item | Owner | Status |
|---|---|---|---|
| D0 | "Confirm email" off on hosted (decision 0011) | [Alex] | **DONE**; verified 2026-09-27 through the management API (`mailer_autoconfirm` true). Re-check on any new project Re-read 2026-11-12 (management API): `mailer_autoconfirm` true Re-read 2026-12-23 (management API): `mailer_autoconfirm` true |
| D1 | **A real email sender, so "Forgot password?" reaches members** | [Alex] | **DONE 2026-09-27**: Gmail `fxetennis.app@gmail.com` with an app password as custom SMTP; read back through the management API (`smtp_host` smtp.gmail.com, port 465, sender "FXE Tennis"). Delivery confirmed by Alex 2026-10-01: *"the reset emails came in just took a while"* Re-read 2026-11-12 (management API): smtp.gmail.com, port 465, sender "FXE Tennis" Re-read 2026-12-23 (management API): smtp.gmail.com, port 465, sender "FXE Tennis" |
| D2 | Reset page allow-listed as a redirect on hosted | [Alex] | **DONE 2026-09-01**; verified 2026-09-27 (`uri_allow_list` is `https://fxe-tennis-admin.vercel.app/reset.html`) Re-read 2026-11-12 (management API): `reset.html` on `fxe-tennis-admin.vercel.app`, `fxeclinics.com` and `www.fxeclinics.com` Re-read 2026-12-23 (management API): `reset.html` on `fxe-tennis-admin.vercel.app`, `fxeclinics.com` and `www.fxeclinics.com` |
| D3 | Supabase plan: the free tier pauses after a quiet week and has no point-in-time recovery; Pro is $25 a month | [John] | **DONE 2026-11-13**: John moved the Volee org, which holds `fxe-tennis`, to Pro (management API, 2026-11-13: plan `pro`; the project ACTIVE_HEALTHY; Supabase's daily backups listed, newest 2026-11-13 06:51 UTC). No pause after a quiet week; point-in-time recovery is a separate add-on, not bought. Our own nightly encrypted backup stays (D4). Before: Alex, 2026-10-21, *"ig were fine for now"* Re-read 2026-12-23 (management API): org plan `pro`, project ACTIVE_HEALTHY, 8 daily Supabase backups, newest 2026-12-23 COMPLETED, point-in-time recovery off |
| D4 | Restore drill (a backup nobody has restored is not a backup) | [me] | **DONE 2026-12-27**, next due 2027-01-27: the 2026-12-27 nightly backup (run 52120146295) decrypted with Alex's key and restored twice into a `supabase/postgres:17.6` container with no network, one expected error ("schema public already exists"), row counts as hosted's; it needs `btree_gist` made first (`backup.yml` says how). Both containers and the dump deleted. Before that, **2026-11-03**: the 2026-11-02 nightly backup (run 41483885958) decrypted with Alex's key and restored into a throwaway `supabase/postgres:17.6` container after `drop schema auth cascade`; one harmless error ("schema public already exists"). Restored: 26 sign-ins, every migration through `20261101000001`, 24 accounts, 24 players, 37 clinics, 31 registrations, 6 payments. Hosted at the same moment: 28, 73, 24, 24, 37, 32, 6, and exactly 2 sign-ins and 1 registration on hosted postdate the backup (read-only query), so every row the backup should hold came back. Container and decrypted dump deleted. Monthly; the one after that was owed by 2026-12-28 (done 2026-12-27; re-dated 2026-12-21 from 2026-12-19, the third re-date for the same reason as on 2026-12-04, still one recipient; every nightly backup from 2026-12-05 to 2026-12-21 succeeded, 10 of 10 since 2026-12-12: every backup is encrypted to Alex's key alone, and his private key is not on John's Mac, so the drill waits for that key or for John's own key added to `.github/backup-recipient.txt` as a second recipient). The nightly backup succeeded 2026-11-12 (run 43250303851); 2026-11-11's failed on the runner's DNS (apt could not resolve its mirror) and the next night's passed Re-read 2026-12-06: every nightly backup from 2026-11-12 to 2026-12-06 succeeded (`gh run list --workflow backup.yml`); the last failure was 2026-11-11, on the runner's DNS; one recipient in `.github/backup-recipient.txt` Re-read 2026-12-23: every nightly backup run since 2026-11-12 succeeded, the newest 2026-12-23 (run 51356673082); still one recipient; no new drill |
| D5 | Tara's real templates and clinics in hosted, through the admin site | [Tara] | **DONE 2026-10-11**: her real clinics are on hosted from 2026-10-04 (read-only query 2026-10-21). Re-read 2026-11-12: 14 published clinics ahead, through 2026-11-20 (read-only query) Re-read 2026-12-23: 14 published clinics ahead, through 2027-01-01, and 8 drafts (`scripts/hosted-read.sh`) |
| D6 | Crash reporting and error alerts: MetricKit crash and hang reports into `app_diagnostics` through `report_app_diagnostic` (decision 0035) | [me]/[Alex] | **OPEN**: both halves are built. The one report (2026-12-18, version 1.1.1) was read 2026-12-27: the crash reporter itself, on a deep report, fixed in `09bc169`, which reaches phones with 1.1.4. The alert is `production-watch.yml`, every hour (2026-12-27). Left: see its first run on `main`. Before: shipped in build 12 (PR #97 merged 2026-10-19; hosted has `20261014000001` and `20261014000002`, 69 of 69 paired; the live privacy page carries the MetricKit sentence; the nightly retention job runs `purge_app_diagnostics()`). Not yet seen end to end: `app_diagnostics` has 0 rows on hosted (2026-10-21), expected until a build-12 phone reports Re-read 2026-11-12: still 0 rows, with 302 devices on hosted; still 0 on 2026-12-06. The nightly purge runs (backup run log, 2026-12-23) |
| D7 | Rate limits on the public functions and sign-up | [me] | **LATER**: low risk at club scale |
| D8 | Drop the dead `clinics.price_cents` column | [me] | **LATER** The column is still on hosted (2026-12-23) |
| D9 | Data export for Tara | [me] | **LATER**: not part of app 1.1.0, which is the juniors release (`22959e6`). Two CSV downloads exist on the laptop: Sign-ups (2026-11-08) and the board report (2026-09-27); a whole-club export does not |
| D10 | Encrypted nightly backups | [Alex] then [me] | **DONE 2026-09-22** (age key; first encrypted run decrypted and checked) |
| D11 | Hosted "Site URL" and the reset email's link (decision 0017) | [me] | **DONE 2026-09-27**: Site URL `https://fxe-tennis-admin.vercel.app`; the reset email now links `{{ .SiteURL }}/reset.html#token_hash=…&type=recovery` (read back through the management API once custom SMTP made templates editable) Re-read 2026-11-12 (management API): Site URL unchanged Re-read 2026-12-23 (management API): Site URL `https://fxe-tennis-admin.vercel.app`; the recovery template still links `reset.html` |
| D12 | Nightly purge of card consents 90 days after an account is deleted | [me] | **DONE 2026-09-27**: the `retention` job ran on hosted, "Card consents purged ...: 0" Ran again 2026-12-23 (backup run log): "Card consents purged (account deleted more than 90 days ago): 0" |
| D13 | **Tara can reset any member by hand**: Players tab → Reset link → Copy → text it. One-time, within an hour, no email, every link audited (`admin-reset-link`, decision 0017) | [me] | **DONE 2026-09-27**: PR #73 merged; `supabase db push` applied 20260927000001; `admin-reset-link` deployed; `hosted-smoke.sh` 63 targets, 0 open; live page checked from outside Re-read 2026-12-23 (management API): `admin-reset-link` active |
| D14 | Sign-in and sign-up rate limits on hosted: every phone at the party shares the club Wi-Fi's one address | [me] | **DONE 2026-10-05** through the management API, read back: sign-ups 300 per 5 minutes per address, auth emails 100 an hour (earlier, 2026-09-27: `rate_limit_verify` 30 → 300, `rate_limit_token_refresh` 150 → 500 per 5 minutes per IP) Re-read 2026-11-12 (management API): emails 100 an hour, verify 300, token refresh 500, OTP 300 Re-read 2026-12-23 (management API): emails 100 an hour, verify 300, token refresh 500, OTP 300 |
| D15 | How many courts the club has | [Tara] | **DONE 2026-09-27**: 5 (Alex), which is exactly what the app allows (1 to 5); no change needed |
| D16 | The website deploys itself from GitHub on every merge to `main` that touches `web/` (`deploy-web.yml`), verified byte for byte, so John can ship without Alex's laptop | [Alex] | **DONE 2026-10-25**: all three secrets set (`gh secret list`); the first run on the merge of PR #106 deployed and matched the live site byte for byte on attempt 1 (`gh run view 40162237668`). Any merge to `main` touching `web/` now ships itself Last run 2026-11-11 succeeded (`gh run list`, 2026-11-12) Every run since 2026-11-12 succeeded, the last 2026-12-22 (`gh run list --workflow deploy-web.yml`, 2026-12-23) |
## E. Testing

The rule (CLAUDE.md, verification asymmetry): the thing that builds a feature
cannot be the thing that certifies it, so every layer below is a different
observer.

| Layer | Runs where | Count (derived 2026-12-23 unless dated) | Gap |
|---|---|---|---|
| SQL probes (rules, privileges, attacks, concurrency) | every PR, and locally | 106 probes plus 42 shell probes (the races, the 200-request rush, the grants list and Supabase's own linter); the suite prints its own check total | none known |
| Stripe pipeline against stripe-mock | every PR | 138 checks plus the Deno error-rule tests (main CI, 2026-12-23) | no junior fee case (backlog). Real Stripe is live since 2026-10-14 (A10): 1033 charges succeeded, 3 failed, 3 refunds by 2026-12-23 |
| Push pipeline against a mock APNs | every PR | 57 checks (main CI, 2026-12-23) | real APNs delivering since 2026-11-05 (C3) |
| Web admin browser tests (Playwright, real sign-in) | every PR | 348 | a cold-start flake after a local reset (backlog) |
| Swift unit tests (pure logic) | every PR | 671 | fine |
| Hosted signed-out smoke (`scripts/hosted-smoke.sh`) | every PR, read-only against production | 294 targets, 0 open (hosted watch, 2026-12-23), including a browser preflight to each function the web admin calls | only the signed-out side |
| XCUITests, player and admin flows, and Apple's accessibility audit | **CI** (section F) | 50 | on GitHub against the `fxe-ci` project on every PR that touches the app, iOS 27 (`scripts/check-ui-test-record.sh`), and iOS 26 every night and on version tags (`scripts/check-ios26-tested.sh`); iOS 18 dropped 2026-12-12, 17 dropped 2026-10-30 |
| Copy gate, secret scan (now Stripe keys too), migration immutability, icon gate, doc checks | every PR | – | none |
| Nightly backup and consent purge | nightly | – | restored by hand monthly (D4, last 2026-12-27, next due 2027-01-27) |
| Calendar feed, clinic photos, reset link harnesses | every PR | each prints its own pass line ("all checks passed", "PASS: clinic photos") | none known |

Missing kinds of testing, in the order they matter:

1. **UI tests in CI**: done 2026-11-21 (section F). The whole suite runs on iOS 27 against `fxe-ci` on every PR that touches the app, its tests, the migrations or the seed, and on iOS 26 every night.
2. **Real-device pass** (C9).
3. **Accessibility pass**: Apple's accessibility audit runs as a UI test on the player's, Tara's and the pro's main screens (decision 0023); still missing, VoiceOver walked by a person on every screen and Larger Text at the largest size on a real phone.
4. **Offline and bad network**: airplane mode on every action; the app should say "Couldn't…" and keep state. Build: a UI test with a stubbed network is expensive; a manual checklist first.
5. **Time-zone and DST**: the window rule has probes across DST; the app's week grouping has unit tests. Missing: a probe on the 3-hour cutoff across a DST change (add to `late_cancellation.sql`).
6. **Load at club scale**: 200 signed-in requests through the API at once (`tests/sql/rush_via_api.sh`, 2026-10-01); a season publish of 60 clinics has never been listed on a phone. Build: seed 60 clinics locally once and screenshot Home and Clinics.
7. **Security review of the edge functions** with the `sql-auditor` agent and an adversarial pass: call every function as anon, as a player, as a player with a forged body.
8. **Dependency audit**: `npm audit` for the web tests. Swift packages: Stripe SDK pinned exactly 2026-09-12 (PR #37); supabase-swift was already exact.
9. **Copy review with Tara**: rounds one to five answered (decisions 0013, 0016, 0024, 0040); round six is G2.


## G. People, decisions and content

| ID | Item | Owner | Status |
|---|---|---|---|
| G1 | The MVP call (`docs/archive/mvp.md`): payments in or out, push in or out | [Alex]+[Kat]+[Tara] | **DONE 2026-09-27**: Alex: payments fully live for the party (A11) and push fully working (C3), *"we want everything 100% functional + even better"* |
| G2 | Tara's review page, **round six**: only her 14 unseen words and 5 laptop tasks, no Questions tab (page version 6, `scripts/build-tara-review.py`). Round four was answered 2026-09-28 (decision 0024) and round five's questions 2026-10-12 (decision 0040); `review-watch.yml` opens an issue whenever she saves | [John] sends, [Tara] answers | **LATER**: Tara answers by text (decisions 0051 to 0064). Re-read 2026-12-23: no round-six link minted (hosted `review_links` newest 2026-09-28, `scripts/hosted-read.sh`). Mint one from the admin site's Testing tab only if wanted (`docs/for-alex.md` §5) |
| G3 | Kat's calls: the tab bar colour, the green text contrast, the green line under the header; and her earlier "tag spec" line (release tags, answered by C10, or analytics tags, not built; `docs/kat-due-diligence.md`) | [Kat] | **DONE 2026-10-01**: keep the system tab bar, the darker green for text, keep the green line (decision 0036); her "tag spec" line is answered by the release tags (C10) |
| G4 | Alex's ticks in `docs/copy-review.md` (sections G to J and the older open rows) | [John] | **OPEN** (Alex stepped back 2026-10-30; John approves): 338 rows unticked in the 48 sections still marked awaiting Alex or John in `docs/copy-review.md`, and 83 more in sections already approved or settled (counted 2026-12-23). Every section since 2026-11-27 is approved by John, or under his standing yes |
| G5 | Tara's logo file and the original court photo | [Tara] | **DONE 2026-10-01**: the logo (the gator in colour, decision 0032, 2026-09-29) and the court photo, which is the one from her 2026-09-26 mockup, in the app since then (Alex, 2026-10-01: *"its legit in the app alr"*); a full-size original would only make it sharper |
| G6 | GitHub: require the hosted smoke check and stop admins bypassing `main`'s protection. Dependabot alerts were on (verified 2026-09-27) | [Alex] | **DONE 2026-10-12**: `gh api repos/Volee-Team/FXE/branches/main/protection` (2026-12-23): `enforce_admins: true`, 15 required checks including "Hosted is closed to a signed-out caller" and the UI tests on a CI project (`.github/required-checks.txt`). **Dependabot alerts are off** on 2026-12-23 (`gh api repos/Volee-Team/FXE/vulnerability-alerts`: "Vulnerability alerts are disabled"); when and why is not known (backlog) |
| G7 | The soft launch: the date, and the first 20 to 30 testers who get the public link | [Alex]+[Tara] | **DONE 2026-11-06**: no separate soft launch; members install from the App Store (C14), 494 member accounts on hosted (`scripts/live-status.sh`, 2026-12-23) |
| G8 | Tara's email to members with the QR code and the public link (question 75, I6); we check her steps before it goes | [Tara] | **OPEN**: her words (question 75, decision 0024). The QR link `/app` points at the App Store listing (I6). Since 1.0.5 she can also use Message everyone, and does: hosted shows one message to hundreds of accounts at once on 2026-12-10 (443), 12-22 (494) and 12-23 (373) (`scripts/hosted-read.sh`, 2026-12-23; what they said was not read). Her email itself is not visible to the model, so the word stays |
## H. The MVP audit of 2026-09-27

Six reviewers (member, admin, money, store, ops, messages), a skeptic per
finding, then a synthesis: 58 findings kept, none refuted. The seventeen
"build now" items were built on five branches in parallel, each verified
by a separate agent, and all merged in PR #75. The questions it raised are 75 to 79
for Tara and A11, C3, C11, C13, D14 and D15 for Alex. The fourteen "after
launch" items are in `docs/backlog.md`.

| ID | Item | Owner | Status |
|---|---|---|---|
| H1 | Money integrity: one fee per player per clinic; Tara records a late cancellation; Money shows what was charged, declined and not charged yet; her own removal no longer shows as the player canceling (branch `money-integrity`) | [me] | **DONE 2026-09-27** (PR #75, `997cc65`) |
| H2 | Stripe robustness: livemode on every payment and sandbox money kept out of the reports; the cutover for A10; a late or lost webhook no longer strands a charge or a new member; deleting an account deletes the Stripe customer; the waiver survives a hard delete (branch `stripe-robustness`) | [me] | **DONE 2026-09-27** (PR #75, `997cc65`) |
| H3 | The app when things go wrong: a way out of the waiver sheet; reload on return from the background and Register at 8:00 without a pull; bad signal shown as bad signal; the rate-limit line; Larger Text honoured (branch `ios-resilience`) | [me] | **DONE 2026-09-27** (PR #75, `997cc65`) |
| H4 | Web admin: This week bounded to this week (plus ended, uncharged clinics), no silent loss past 1000 rows, supabase-js vendored at an exact version (branch `web-admin-bounds`) | [me] | **DONE 2026-09-27** (PR #75, `997cc65`) |
| H5 | Push, the app's half: banner while open, a tap opens the clinic, the badge clears (branch `push-client`) | [me] | **DONE 2026-09-27** (PR #75, `997cc65`) |
| H6 | Password reset without email (D13) and the scanner-proof reset page (branch `admin-reset-link`) | [me] | **DONE 2026-09-27** (PR #73) |
| H7 | **Payouts on the Money tab** (the balance, the next deposit and its date; Tara's "when will $ be in my account") and dispute alerts in Action Needed, so Tara never needs the Stripe dashboard day to day | [me] | **DONE 2026-09-28.** On hosted, `20260928200001` is applied (69 of 69 paired, 2026-10-21) and the functions API shows `stripe-payouts` v7 and `stripe-webhook` v18 ACTIVE; the live `index.html` carries the Payouts card (curl, 2026-10-21) |
| H8 | Walk on a real phone what the simulator could not: a push tapped with the app in the background, the Home spinner on a slow connection, Accept and Decline on the lock screen, a haptic | [John]/[me] | **OPEN**: walk it on the newest build, 1.1.2 (build 25), on the App Store since 2026-12-17. Push reaches phones: 3139 of 3405 delivered in 14 days (C3, `scripts/live-status.sh` 2026-12-23). No record of the walk in the repo |
## I. Polish for the party (2026-09-28)

Alex, 2026-09-27: *"do as MUCH as you possibly can w building and testing
everything ... make the app as POLISHED as possibly and best feeatures"*.
Four branches, three of them built by separate agents from a written brief,
each checked by an independent reviewer or the sql-auditor, then merged on
`polish-0928` and verified there as one.

| ID | Item | Owner | Status |
|---|---|---|---|
| I1 | Tara's notification catalogue in her words, from the database (#1, #3, #5, #6, #13 to #15), one message per event under a double tap (decision 0022) | [me] | **DONE 2026-09-28.** On hosted, `20260928000001` and the uninvite message `20260928500001` (decision 0024) are applied, 69 of 69 paired (2026-10-21) |
| I2 | Accept and Decline on the invitation push; Add to Calendar (nothing about where); Remind me at the player's own opening; haptics and the chip's change (decision 0023) | [me] | **DONE 2026-09-28**: merged with `polish-0928` and in every build since (`v0.1.0-rc5` onwards). Seeing the lock-screen buttons on a real phone is H8 |
| I3 | Text anyone can read: Larger Text followed live, Apple's accessibility audit as a UI test on every main screen, the clock readable on navy, Return through the forms, page titles in the guide's serif, outlined tab icons (decision 0023) | [me] | **DONE 2026-09-28**: `FXETennisUITests/AccessibilityAuditUITests.swift` on `main`; the suite passed on iOS 26.2, 18.6 and 17.5 on 2026-10-19 UTC, fingerprint `96d01ac99a1a364c`, 288 unit and 27 UI (`docs/ui-test-runs.log`) |
| I4 | Payouts and chargebacks on the Money tab (H7, decision 0021); the Action Needed crash on the first declined card fixed | [me] | **DONE 2026-09-28**, with H7 |
| I5 | Tara's questions from this round: 79 narrowed, 88 to 90 new | [Tara] | **DONE 2026-09-28**: answered in round four (decision 0024); 92 to 95 are the next round's |
| I6 | The QR code for members (question 75): it points at `/app` on the admin site, which forwards to the install link, so the printed card never changes; Tara's printable card under Players → QR code for the app | [me]/[Alex] | **DONE** 2026-11-03: `INSTALL_URL` is the App Store listing `https://apps.apple.com/app/fxe-tennis/id6814658300` (Apple's lookup for `com.fxetennis.app`, 1.0.0 released 2026-10-28, C14); the browser test "the committed link is FXE Tennis on the App Store" pins it. Live `/app/target.js` carries it (curl, 2026-11-12) Re-read 2026-12-23: still the App Store listing |
| I7 | Build 6 for players: instant open (decision 0028), Siri and Spotlight, Subscribe in Calendar (0029), every held clinic on Home, clean titles, placeholders, a declined card that says why (0026) | [me] | **DONE 2026-09-29**: PR #81 merged on 27 green checks; locally `Executed 232 tests, with 0 failures` (unit) and all 22 UI tests at the time (the declined-card one run with the local service key); tagged `v0.1.0-rc6` |
| I8 | Build 6 for Tara: pros and their Today screen (0025), Resolved (0026), saved messages (0030), a player's history, Copy to next week and the court sheet (0027); a clinic never published never reaches a player (20260929000001/2) | [me] | **DONE 2026-09-29**: `supabase db push` 60 of 60 paired, the six functions redeployed, `deploy-web.sh` matched byte for byte, `hosted-smoke.sh` 156 targets, 0 open |
| I9 | Tara's questions 92 to 100 and 73 on round five of her review page | [me]/[Alex] | **DONE 2026-10-12**: answered by text (decision 0040), all but 101 (Foxcroft's share, her meeting) |

## J. After launch (added 2026-11-14)

| ID | Item | Owner | Status |
|---|---|---|---|
| J1 | A charge Stripe took sat at Processing: the webhook answered 200 and recorded nothing (backlog, Fixed, 2026-11-14) | [me] | **DONE 2026-11-14**: PR #146 merged (`0c9ac1f`); the stuck $23 recorded by resending Stripe's event. Still holding: none stuck at Processing, 1033 succeeded (`scripts/live-status.sh`, 2026-12-23); `stripe-webhook` now version 23 |
| J2 | Ask Stripe about a charge it never answered for (decision 0057, PR #144), the backup to J1 | [John] | **LATER**: PR #144 closed unmerged 2026-11-16 (`gh pr view 144`); J1 has held since: none stuck at Processing (`scripts/live-status.sh`, 2026-12-23) |
| J3 | Switch the level check back on (decision 0048; `app_settings.level_check_enabled`) | [Tara] then [me] | **DECIDE** (Tara): on 2026-11-27 (`20261127000002`) and off again 2026-11-30 at her request, relayed by John (`20261130000002`); hosted `level_check_enabled` false (`scripts/hosted-read.sh`, 2026-12-23). Since 2026-12-04 players set their own rating (`20261204000001`, her ask of 2026-12-03), so switching it on now lets a player raise their own rating past it (decision 0048, amended 2026-12-03). Questions 136 and 142 still open; 138 is answered by that ask |
| J4 | 1.0.4: the pros set the 105 rounds in their week (decision 0056) | [John] | **DONE 2026-11-18**: PR #142 merged 2026-11-16; 1.0.4 on the App Store from 2026-11-18 (Apple's lookup, 2026-11-27) |
| J5 | Juniors and summer camp (Tara's six-page flow of 2026-11-07) | [John] | **OPEN**: phases 1 and 2 (server, Tara's laptop, the junior waiver, the parents' site and the app; #151, #152, #169, #171 to #173, merged 2026-12-01 to 12-03) are on hosted (109 of 109 paired) and in 1.1 (build 22) on the App Store since 2026-12-05. **Sign-ups are open** since 2026-12-07 for members and 2026-12-11 for everyone: 14 sessions published, first class 2026-12-28, last 2027-02-27; 25 sign-ups, 24 drop-ins (15 approved, 9 declined), 111 active children, junior waiver `junior-2026-12` (`scripts/hosted-read.sh`, 2026-12-23). No junior fee charged yet. Left: the first classes and fees; summer camp (phase 3, `docs/juniors/plan.md`). Open: questions 168 to 170, 173, 177 to 179, 184, 187, 195, 196, 208 |
| J6 | Court reservations and the pool | [Alex]+[Tara] | **DECIDE** (Alex and Tara): the money and ownership terms, since Tara may run it through her own LLC and the repo is public. John's server for courts, step 1, and Tara's Courts tab are in PR #221, switched off (draft #148 closes with it; `gh pr view 221`, 2026-12-23). 2026-11-30 call: courts and juniors by about 2027-01-15, the pool in February or March; Tara keeps ReserveMyCourt about one more year |
| J7 | Tara's note "Next update from 11/12" (her words in `docs/roadmap.md`) | [John] | **OPEN**: released in 1.0.5 (2026-12-02): items 3, 6 to 10 (#157 to #160 through #162), 2 (private clinics, decision 0062, #164), 11 (pros get every message, `20261127000004`, `20261130000007`), and the call's Message everyone to members, non-members or everyone (#164). Item 4 is J3; item 5 was overruled (2026-11-25). Left: item 1, photos on the message board: the server is live (#167, `20261202000001`, `clinic-photo-upload` active); the screens are in #268 (websites) and the app's next version (issue #266). Item 12 not reproduced (the player is not known) |
| J8 | Elite days on screens: Tara makes one on the laptop (Audience Juniors, then the program), parents see their child's Elite days and register on the members' site, then the app (decision 0063 §5) | [me] | **DONE** 2026-12-09 (#192): Tara makes an Elite day with New clinic, Audience Juniors, then the program; parents see and register their child on the members' site and in the app (`ChildClinicsSection.swift`, `web/play/play.js`); `scripts/check-rpc-callers.sh` found all three functions called; migration `20261209000001` goes to hosted the day it merges. First class the week of 2027-01-04, so members open Thursday 2026-12-31 |
| J9 | Server functions with no screen yet: Tara's count of app versions (`admin_app_versions`, 2026-11-30), and resetting a leaked calendar link (`reset_my_calendar_feed`, decision 0029) | [John] | **DECIDE** (John): build each screen, or mark it internal in `scripts/rpc-without-caller.txt` (`scripts/check-rpc-callers.sh`, 2026-12-23: still no caller for either; the pros' clinic board got its screen with issue #266) |
| J10 | Pros on Elite days: a child on a juniors clinic shown in `pro_week` and `pro_today`, with the court, rounds and Came / No-show a pro has for adults (decision 0068 left them hidden: five guards, pinned by `pro_role` r10) | [me] | **OPEN**: merged 2026-12-11 (#199, in tag `v1.1.2-25`, on the App Store since 2026-12-17) and on hosted (`20261211000001`, read 2026-12-23): it moves all five guards at once; `pro_role` r10 now pins that a pro sees, seats, courts and marks the child (8 rows red before the migration). Left: seeing it with a real child. No Elite day is on hosted yet (0 juniors clinics, 2026-12-23), and Elite starts the week of 2027-01-04, so members' sign-up would open Thursday 2026-12-31 |
| J11 | Tara sees the pros' session no-shows: her session roster (`admin_junior_session_roster`, laptop and phone) lists Can't Attend but not a pro's Came / No-show on a session child (decision 0068 §5) | [me] | **OPEN**: the laptop half merged 2026-12-11 (#199, in tag `v1.1.2-25`): `20261211000002` (on hosted, read 2026-12-23) adds `no_shows` to her roster and the laptop shows "No-show: Jan 11." (`pros_juniors_week` w7, the web test red without the line). Left: her phone has no session roster yet |
| J12 | Courts for members on screens: the app's Book a Court and My Courts for TestFlight testers (`courts_available_for_me`, `court_day`, `book_court`, `cancel_court_booking`, `my_court_bookings`; decision 0058, `docs/courts/plan.md` step 3), then the members' site once `courts_live` is on | [me] | **OPEN**: server and Tara's laptop in PR #221 (`20261211000005`, not on hosted, 2026-12-23); no app or members' site screen calls the five functions yet (`scripts/rpc-without-caller.txt`); the app screens come in the TestFlight build after 1.1.2 (John, 2026-12-11) |
| J13 | Tara's answers of 2026-12-26 (decision 0072, points 6 to 11): late request on a full clinic, two notices for her, day and time in two notices, walk-in details after the season, two lines of copy | [me] | **OPEN**: approved by her 2026-12-26 16:32; built the same day on branch `tara-1226` (`20261228000001` to `20261228000005`, `tests/sql/tara_answers_1226.sql`). Point 9 (walk-in details) is held on branch `walkin-details-1226` until she answers question 225: as built it would erase a one-day camp's walk-in the next night. Left: its pull request, the push to hosted, and an app release for the phone's half (the late request question and the two lines) |
| J14 | Sign up first, Tara answers after, in the app (decision 0073): the parent's card and Bookings show her waiting line with Cancel and no second Register, and the line after a no; Tara's phone lists the sign-ups waiting, with Approve and Decline, and a `signup_request` notice opens it; the six changes are listed in 0073's known limits | [me] | **OPEN**: the server, the laptop and the members' site are built (`20261226000002`); the app's half is built as 1.1.4 build 27 and waits for its upload. The database goes first: against the old one, Tara's phone says "Couldn't load everything." Until 1.1.4 is out a parent on 1.1.2 or 1.1.3 reads Tara's line only in the notification, and Tara answers on her laptop |

**What the 2026-12-23 pass could not read.** These rows keep their word on the
evidence already in them, because it sits in a dashboard, on a phone or with a
person: A7, A8 and A10 (Stripe's own settings; that charges are recorded shows
the webhook works), A12 (the test endpoint), A14, C1, C2 and C12 (Apple's
account; the lookup confirms only the seller), C4 (App Store Connect's privacy
answers), C7, C9, C11, C13, D10 (the decryption check), D15, G1, G3, G5, G8
(her email), H8 and I9. Rows A2 to A6, A11, A13, C5, D7, D9, H1 to H7, I1 to
I5, I7, I8, J4 and J8 are history or LATER: the decisions, commits, tags, merged
pull requests and hosted migrations they name were checked to exist, and what
they describe was not run again.

## F. The CI Supabase project (Alex asked 2026-09-12; corrected 2026-09-13; decided 2026-09-18)

**DONE 2026-11-21 (John): the `fxe-ci` project exists** in the Volee organization, on the Pro plan option 1 describes (about $10/month on top). Its three secrets and the variable are set, its auth settings match `supabase/config.toml` (pushed from a scratch copy linked to it, never from a checkout linked to production), and it holds seed data only. `ios-ui-tests` now runs the whole suite on iOS 26 and iOS 18 (iOS 27 and 26 since 2026-12-12) on every pull request that touches the app, its tests, the migrations or the seed (`scripts/ci-ui-tests.sh`), and a pass is that PR's UI test record (`scripts/check-ui-test-record.sh`). A Mac run recorded in `docs/ui-test-runs.log` still counts. The decision below is kept as history.

**Decided 2026-09-18: option 3.** Alex: *"nahh unless we really need it no more money for now."* No CI project, no Pro plan. The 50 XCUITests run on a laptop before every TestFlight build and the run is pasted into the changelog entry for that build; the `ios-ui-tests` job stays green with its notice until the three settings exist, so switching later is a dashboard visit and two secrets, nothing in the repo. Revisit when the first paying member exists (D3 wants point-in-time recovery then anyway). The rest of this section is kept as the record of why.


Alex gave the go-ahead on 2026-09-13 ("exact steps for me or can you do it all?"); the create was attempted the same day and refused, see below. Would it help a lot? Yes: it is the only way to run the 50 XCUITests on every PR, which is the layer that walks the app like a member does. The macOS runner has no Docker, so it cannot host the local stack; a small hosted project it can reset to the seed is the practical answer. Everything on our side is built and waiting (2026-09-13): the Debug app accepts `FXE_SUPABASE_URL` / `FXE_SUPABASE_ANON_KEY`, the UI tests forward them, and the `ios-ui-tests` job resets the project with `supabase db reset --db-url` and runs the suite with one retry. The job stays green with a notice until the secrets exist.

**Does it use the Volee slot? Yes, and Alex was right.** The 2026-09-12 version of this section said the free plan is two projects per organization. It is two active free projects per *user* across every org they own: `supabase projects create fxe-ci` on 2026-09-13 was refused with "Alex-Epstein (2 project limit)", because Volee and `fxe-tennis` already fill it. Three ways out, cheapest first:

1. **Pro on the FXE org, $25/month.** Removes the pause-after-a-week risk and adds point-in-time recovery for production (row D3 wanted this before real members anyway). The extra `fxe-ci` micro project on a Pro org bills about $10/month on top. Roughly $35/month total.
2. **A second free owner.** A free org owned by someone else (Tara's own Supabase account, or an account Alex creates for the club) gets its own two free slots. Zero cost; one more login to keep track of, and Alex would need to be invited as an admin.
3. **No project: keep running the UI suite on a laptop before every TestFlight build**, and record the run in the changelog. Free, honest, and the weakest of the three.

What it needs from Alex once a project exists: its database password stays with him; set three things in GitHub, Settings → Secrets and variables → Actions: secret `CI_SUPABASE_DB_URL` (the session-pooler connection string, port 5432), secret `CI_SUPABASE_ANON_KEY` (the project's publishable key), and variable `CI_SUPABASE_URL` (`https://<ref>.supabase.co`). The next Swift change then runs the suite. Guardrail: the CI project holds seed data only, never Tara's.

---

## Done log

Rows stay in their tables with DONE; this is the short history.

- 2026-11-21: F the CI Supabase project; the UI suite runs on every app PR.
- 2026-11-11: C1, C2, C12 FXE on Volee LLC's account, push on the LLC's key.
- 2026-11-06: G7 launched at the party.
- 2026-10-12: I9 round five answered (decision 0040).
- 2026-10-05: D14 sign-up and email limits raised.
- 2026-10-04: A7 Tara's live Stripe account active.
- 2026-09-28: I2, I3 the polish round merged.
- 2026-09-27: A1, A8 Stripe keys and webhook; D12 the consent purge's first run; D2 and D0 re-verified.
- 2026-09-22: D10 encrypted backups.
- 2026-09-21: C5 account deletion; A3 Tara's policy answers.
- 2026-09-12: the privacy manifest's first version (C4, open again since); Stripe SDK pinned (section E, item 8); the first restore drill (D4); the docs audit.
