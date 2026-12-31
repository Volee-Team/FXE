# FXE Tennis Roadmap

What is in each version, what is deliberately not, and where Tara's ideas go
when they arrive mid-build. **When she asks for something, it lands here first.**
Nothing gets built straight off a text message.

**This file carries no status.** Alex, 2026-10-12: *"we have tons of docs and
some are becoming outdated and we need a SOLID system and ASOT to stick to"*.
Status lives in four places only: `docs/launch-checklist.md` (work, LATER
included), `docs/backlog.md` (bugs), `docs/questions-for-tara.md` (questions)
and `docs/decisions/README.md` (decisions). A row here says one of three
things:

| Says | Means |
|---|---|
| **built** | On `main`. `docs/architecture.md` names every table, function, screen and test behind it, and CI fails if one is missing there |
| **checklist X** | Scheduled before launch. Row X of the launch checklist carries the status |
| nothing | An idea nobody has scheduled. Where it depends on something outside our hands, the row says what |

Re-check a "built" against the code whenever you touch a row. On 2026-08-13
this file said "not started" for an iOS app that eight commits had already
delivered: **a roadmap that lies in the optimistic direction wastes a day; one
that lies in the pessimistic direction hides finished work and gets it
rebuilt.**

---

## v1: the version that replaces the notebook

The bar: Tara stops running her program from texts, a spreadsheet, and a
handwritten court sheet. Nothing more.

### Backend

| Feature | |
|---|---|
| Accounts, players, clinics, templates, registrations | built (`20260728000001_core_schema.sql`) |
| Service-week registration windows (member Thursday 8 AM, public Friday noon since decision 0046) | built (decision 0001, `registration_window_rule.sql`) |
| Member priority, capacity, Waitlist | built (`register_for_clinic`, `capacity_race.sh`) |
| Waitlist moves by Tara's hand only: Move In before clinic day, an invitation on clinic day (decision 0047); invite anyone (0051); never auto-promoted | built (`place_player`, `respond_to_invitation`) |
| Cancellations both sides, archive never delete | built (`cancel_registration`, `cancel_clinic`) |
| Information hiding enforced in Postgres, not the UI | built (`information_hiding.sql`) |
| Privilege-escalation fix and attack probe | built (`privilege_escalation.sql`) |
| Pricing by membership and length, snapshotted onto the registration | built (decision 0002) |
| `revenue_summary()`: the four numbers and the money | built |
| Court assignment 1 to 5, admin only | built (`assign_court`) |
| Clinic messages with audience targeting | built (`send_clinic_message`, `clinic_messaging.sql`) |
| News with audience and unread tracking | built on the server (`my_news`); no screen, by decision 0006 |
| The SQL probe suite plus the race probes, green in CI on every push | built (`bash tests/run-probes.sh` prints its own totals) |

### iOS app

| Feature | |
|---|---|
| Xcode project, brand tokens, the gator mark and the app icon (CI fails if the icon goes missing) | built |
| Sign in and sign up: profile screen with Tara's Screen-4 copy, `create_my_account` | built |
| Profile: NTRP "?" explainer, Edit details (name, phone, rating); membership stays Tara's to correct | built |
| Browse clinics: "Registration opens" state, finished clinics drop off, closed state with "Message Tara", week grouping, five-week horizon | built |
| Clinic details: name, day, time, price for *this* player, description, message board | built |
| Register, Cancel, Leave Waitlist | built |
| Accept or decline an invitation | built |
| The bell: notification center, unread badge, read state in the database | built |
| My Clinics, grouped by week, each with its status chip; Past under it | built |
| Manage tab for Tara: Action Needed, rosters, Move In / invite from the Waitlist, invite anyone, cancel invite, message audiences | built |
| Late requests: registration closes 3 hours before start; inside that a player can ask Tara | built (`request_late_spot`) |
| Confirmation dialogs on destructive taps | built |
| Push notifications on the lock screen | built (decision 0008; checklist C3) |
| News screen | Not in v1: decision 21 cut the tab (decision 0006). The model and repository stay |

### Test health

Counts are not written here; the suites print their own and
`bash scripts/check-doc-claims.sh` derives them. What exists: the SQL probe
suite, the Playwright browser suite, the Stripe pipeline against stripe-mock
(`tests/stripe/run.sh`), the push harness (`tests/push/`), Swift unit tests,
and XCUITests for player, admin and pro flows. Since 2026-11-21 the XCUITests
run in CI on every pull request that touches the app (launch checklist §F);
the `ui-test-record` CI job checks that a green run exists.

**History worth keeping.** The XCUITest suite was 0 of 4 on 2026-08-14, not the
"2 of 4" claimed in `ed88c1f`. Three causes, two of them the same mistake:

1. `FXETennisTests/` was empty, so the target built an `.xctest` with no
   executable and **every** `xcodebuild test` exited 65 regardless of the UI
   tests' own result. `build-for-testing` still succeeded, which is why it went
   unnoticed.
2. `clinic.card` on Home and `profile.signOut` on Profile were set on the view
   *inside* the button rather than on the button, so `app.buttons[...]` matched
   nothing. `ClinicsView:84` had it right; Home drifted in `8357fb9`.
3. The status assertion compared against visible chip text, but `StatusChip`
   collapses to one accessibility element publishing its **VoiceOver** label. It
   now asserts the documented strings from `docs/archive/design-system.md`, which pins
   the accessibility contract too.

### Web admin, at `fxe-tennis-admin.vercel.app`

Tara's weekly setup, on a laptop (her call, 2026-08-02). Nobody becomes
an admin by signing up; a new club's coach is made one by hand (`clubs/README.md`).

| Feature | |
|---|---|
| Sign in and first-time sign up; create, edit and publish clinics; windows and prices derived automatically | built |
| Templates: "Start from a template" and save-as-template; archive and restore | built (`admin_set_template_archived`) |
| Rosters: You're In!, Waitlist, Response Needed; Move In / invite from the Waitlist, invite anyone, cancel invite | built |
| Message players by audience. **Five audiences, not the three of decision 0005**; the enum's extra two are kept, Unpaid hidden while `zelle_allowed` is false; a sixth, one player (`player`), since 0051 | built |
| Walk-up "Add player": forgiving search, one tap to You're In! | built |
| Cancel clinic, web (two clicks) and phone (More menu with a confirmation); everyone live is told | built |
| Court dropdown on every roster row, web and phone; You're In! reads in court order | built |
| One-tap unpaid reminder, web and phone. Not rendered while `zelle_allowed` is false (decision 0013) | built |
| Money: the four numbers, per-clinic lines, the card-payments ledger, payouts and disputes (decision 0021), the board report (question 73, decision 0040) | built |
| Player directory, web and phone: search, private notes with "Edited <date>", membership correction, deactivate | built |
| Action Needed: late requests, cancellations and invitation replies | built |
| Forgot password on both sign-in screens, landing on `web/reset.html`; Tara's own reset link (decision 0017) | built |
| Tabs: This week, Players, Juniors (2026-11-18), Sign-ups (2026-11-08), Money; canceled clinics behind Show canceled | built; Courts is checklist J12 |
| Tara's cancellation policy as decision 0013 left it: no courtesy, 3-hour cutoff, no-shows marked, card required, the waiver before the first spot, Delete my account keeping history | built (decisions 0012, 0013) |
| Past under My Clinics, the notifications-off line on Home | built (`my_past_clinics`) |

### Ship

The dates and the critical path are in `docs/launch-checklist.md`: the launch
party is 2026-11-06 (decision 0024). Internal TestFlight goes through John's
account (decision 0014).

Alex, 2026-08-19: *"we're not in a big rush, I can do it as an org from the start"*: the LLC account from day one, no personal-account TestFlight shortcut, and John's Volee login (which Alex holds) is not used for FXE. Superseded by decisions 0014 and 0042: TestFlight and the first release went through John's account, then Volee LLC by App Transfer (checklist C12).

| Step | |
|---|---|
| App icon, sign-up that makes a usable account | built |
| Privacy manifest | checklist C4 |
| Account deletion in the app | checklist C5 |
| Tara's real clinics in hosted, through the admin site | checklist D5 |
| Apple developer account: Volee LLC (FXE Tennis, LLC enrollment dropped) | checklist C1 |
| Team, certificates, the App Store Connect record under Volee LLC; same bundle id, moved by App Transfer | checklist C2, C12 |
| Privacy policy on a URL | checklist C6 |
| External TestFlight, Beta App Review, the App Store listing, Apple's review account | checklist C11, C7, C13 |
| The soft launch and Tara's email to members | checklist G7, G8 |

---

## v1.1: the next one

| Feature | |
|---|---|
| **Stripe, card on file** (decision 0009): schema, ledger, edge functions, the card screen, Tara's per-person Charge (decision 0037), refunds on the laptop, the stripe-mock harness in CI | built. Turning it on and going live: checklist A2, A9, A10, A11, A13, A14 |
| **Juniors.** Deferred by Tara to November or the spring session (decision 0007 §6). The enum value is already in the schema, so this is UI work, not a migration. Tara, group text 2026-11-05: *"can we get a rough idea as to when we can put juniors in on the app? ... Just wondering if it's possible to have this done by January 1?"*; John: yes, before January 1, once she sends the doc. Target 2027-01-01. Her doc arrived 2026-11-07 (`docs/juniors/spec-2026-11-07.md`); the plan, in five phases, is `docs/juniors/plan.md`; her decisions since are 0057 to 0070 | winter sessions, drop-ins and Elite days built; the rest is checklist J5 |
| Parent accounts managing children, junior age groups | built (decisions 0057, 0061, 0065) |
| Duplicate a week: Copy to next week, as drafts she checks and publishes | built (`admin_copy_week`, decision 0027) |
| Add to Calendar (nothing about where goes into the entry) | built (decision 0023) |
| Attendance check-in | built as Came and No-show on the roster (`admin_set_no_show`) and the pros' Today screen (decision 0025) |
| Data export for Tara | checklist D9 |
| **A members' website with the app's full functionality**, for the club's few Android users (call of 2026-10-19 with Tara, Kat, John and Wayne; Alex: *"not urgent this second"*, a new domain to come). Same Supabase project, same views and RPCs, so the information hiding holds by construction (hard rule 1); the web admin's sign-in and `supabase-js` are the starting point | built (decision 0043): `web/play/`, merged 2026-10-25 (PR #104), live at /play/ and fxeclinics.com; no push yet |

---

## Player-facing polish: the wow list (Alex, 2026-09-27)

Alex: *"wow things need to be very user facing, not for tara and kat"*, and
*"WE WANT EXTRA FEATURES NOT JUST MVP"*. Ideas are not scheduled until Alex
picks them.

| Feature | |
|---|---|
| Accept and Decline right on an invitation's notification | built (decision 0023) |
| Tara's own words on every notification the club sends, the same on the lock screen and in the bell | built (decision 0022) |
| Add to Calendar on a clinic you're in | built (decision 0023) |
| Remind me: a notification at the moment registration opens to you | built (decision 0023) |
| A tap you can feel when you land a spot; the status changes smoothly | built (decision 0023) |
| Text that grows with Larger Text, live; Apple's accessibility audit on every main screen | built |
| A readable clock over the navy screens; page titles in the club's serif; outlined icons | built |
| Return moves through sign-in and the profile form | built |
| "Hey Siri, when's my next clinic?", and your next clinic in Spotlight (App Intents) | built (`NextClinicIntent.swift`) |
| Instant open: the last load shown at once and refreshed behind it, so the app also works with no signal at the courts | built (decision 0028) |
| Placeholders shaped like the list while it loads, instead of a spinner | built |
| Your clinics in your calendar automatically (a subscribed feed; times only, never where) | built (decision 0029, `calendar-feed`) |

Found while walking the app for the build 5 demo, which was sent to Alex on
2026-09-28, and fixed the same day: a clinic you hold more than five weeks out
was on no screen at all; titles scrolled under ghosted content on iOS 26 (a
solid edge now, `scripts/check-title-edge.sh`); Delete my account moved to the
foot of Profile.

**Ideas, not scheduled:**

| Idea | Depends on |
|---|---|
| A Home Screen widget: your next clinic and its time | An App Group on com.fxetennis.app under Volee LLC (now possible, C12 done) |
| Sign in with Apple: one tap, no password to forget | A Services ID on Volee LLC's account and Supabase's Apple provider |
| Saved passwords offered for the club's site and app together | Volee LLC's team id (FBJXDTHTN4) in a file on the admin site (associated domains) |
| Clinic day on the Lock Screen (a Live Activity: "Tonight 7:00, You're In!") | After launch (push is live, C3) |
| Your season on Profile: clinics played, from the Past list | The words are Tara's |
| The forecast for the hour you play | Tara first: it names the club's town |
| Share a clinic with a friend | Tara: she hides FXE from non-members, so this is her call first |

## Tara's tools: the laptop list (2026-09-28)

The app organizes; she decides. Each of these saves her time without making
a decision for her.

| Feature | |
|---|---|
| **Pros** (question 71, decisions 0024 and 0025): her pros see the week ahead (0051) and who is in it, set courts, mark Came, No-show and late cancels on the day; never anything financial, never an invitation. Only she makes someone a pro. Pros skip the waiver and the card step (question 96, decision 0040) | built (`pro_role.sql`, `ProTodayView.swift`, decision 0051) |
| **A declined card blocks sign-up until a new card is saved** (question 78), and **Resolved** on a declined card she won't chase (question 83) | built (decision 0026) |
| **A court sheet to print**, in place of the handwritten one | built (`web/sheet.html`, decision 0027) |
| **A player's history at a glance** on her directory and beside each name on the Waitlist; every cancel counted, "12 played, 5 canceled (2 late), 1 no-show" (question 105) | built (`admin_player_history`, decisions 0027 and 0040) |
| **Copy this week to next week**, as drafts | built (`admin_copy_week`, decision 0027) |
| Her saved messages: sentences she sends often, kept in her words, sent in one tap | built (decision 0030) |
| **Charge each person on their own tap** (2026-10-02): a green Charge $18 beside every name once a clinic ends, phone and laptop; Remove means not charged; Charge clinic retired from both screens | built (decision 0037) |
| **Waive** a late-cancel fee, with Undo, and the red "Late cancellation" flag that keeps the name on her list (questions 81 and 106) | built (decision 0040) |
| **Accept needs a saved card** while cards are required, as Register does (question 107) | built (decision 0040) |
| **A private note for Tara at Register** (Tara, 2026-10-11): a box above Register with her example ("please put me on court with my friend Jane") and "Only Tara sees this"; she reads it beside the name on her roster, phone and laptop. Only she and the writer can read it, enforced in the database. Not on the printed court sheet unless she says so (question 110) | built (decision 0039, `tests/sql/registration_note.sql`) |
| **Charge half (rain)** and change a clinic's price any time; a no-show and a late cancel pay full (questions 102 to 104, 143) | built (decision 0053) |

**Asked for, not scheduled:**

| Idea | Note |
|---|---|
| **Refunds from her phone** (Alex, 2026-10-06) | A refund today is the laptop's Money tab (whole amount, once, two clicks) or Stripe's own dashboard, which the webhook records. The phone has no Refund, yet tells her "Already charged: refund it first" when she removes a charged player, which is a dead end on the phone. `admin_refund_payment` exists; the phone needs a Refund beside Charged on the roster. Refunds stay whole (question 108, decision 0040) |
| **Everything from her phone** (Tara, 2026-10-02, via Alex: *"EVERYTHING she possibly can from her phone ... in a perfect world get rid of the dashboard"*; Alex: not top priority) | Laptop-only today: new and edit clinic and publish, templates and Copy to next week, add a walk-up, the Money tab (ledger, refunds, payouts, disputes), a player's reset link, the board report and the court sheet (a share sheet on the phone, not a printer). Every one is a screen over a server function that already exists; about three or four sessions. The laptop stays as her backup |
| A Sunday-night email: next week's sign-ups, cards to chase, requests waiting on her | The club's mail sender |
| More for two of her pros, when she asks ("Eventually", question 71) | |

Settled in round four and built: a Contact Tara link (question 76), no Stripe
receipts (question 86: "No receipts"; the Stripe setting is checklist A14).

---

### Tara's list "Next update from 11/12" (her shared note, read 2026-11-25)

Her words, in her order. Nothing here is decided beyond them.

1. *"able to add pictures to the message board for a clinic."*
2. *"private events/clinics and allow me to privately invite people to that clinic for payment. Maybe I still can do this actually but not “publish” it?"*
3. *"find myself wanting to click on name in clinic list and send them a message."*
4. *"only 4.0’s or higher get in to 4.0+ clinic"*: the level check (decision 0048), switched off on hosted since 2026-11-06.
5. *"double 105’s - don’t allow nonmembers to sign up for 2 “105”s. Allow them to do so starting Wednesday (48 hours before)..."*: overruled by her texts of 2026-11-24 and 11-25, decision 0015 §13.
6. *"when the admin sees a notification, when they click on it have it go directly to the actual notification spot"*
7. *"in the admin notifications, after the clinic is over, it needs to get rid of the notification that somebody is asking to get into the clinic. Basically everything after the clinic is over needs to be erased. Besides having to charge that clinic"*, and by text 2026-11-23, *"Only notification I should see is if the clinic hasn’t been charged yet"*. Seen on a canceled clinic: PR #157.
8. *"when somebody requests to be added to a clinic, the day of and they don’t accept the invite, that person should still get notification if the clinic is canceled"*
9. *"are you sure you want to send this message with a recap of the message to players"*
10. *"when canceling, allow me to send a message when I cancel"*
11. *"pros should get all messages"*
12. *"it’s 9:30 AM on Monday. and somebody said they can’t see the 10:30 AM lesson today on the app to request a spot"* (2026-11-23; that clinic closed at 7:30 and was canceled at 9:45; the player is not known).

### The 2026-11-30 call (Tara, John, Alex)

Recorded as said; prices were thrown out on the call and are not decisions.

- **Next update:** a message to everyone on the app, to members only, or to non-members only. Tara's first use: thank people and ask for an App Store review, with a link to the listing (no reward for a review: Apple forbids it).
- **Juniors:** checklist J5 and `docs/juniors/plan.md`.
- **Court reservations, juniors, the pool:** John hopes to have courts and juniors done by about 2027-01-15; the pool in February or March. Tara expects to keep ReserveMyCourt about one more year (checklist J6).
- **Selling it to other clubs:** tiers were discussed (sign-ups; plus Stripe; plus court reservations; plus a minimal pool check-in), with a one-time setup fee and a monthly price, not before February. Public prices, read 2026-11-30: ReserveMyCourt at most $360 or $450 a year (per reservable amenity, about 700 clubs); CourtReserve from $159 to $549 a month, its branded app only on the top tier with a $499 setup; PlayByPoint from $199 a month. Apple 4.2.6: see "Kat's ask" below.
- **A court used for two sports** (Tara, 2026-12-27, for other clubs): some clubs have tennis courts that double as pickleball courts, so a tennis booking must block the pickleball space it overlaps, and the other way round. Nothing at FXE needs it.
- **Volee inside it:** a button or tab that opens Volee.

### Tara's "New update for app" (her text of 2026-12-10, relayed by John)

After three parents tried juniors sign-up ("they said easy!"):

1. **Pros see member or non-member** on each player, next to the rating.
2. **Collapse a box on the laptop.** "If I don't want to see the 20 kids I approved, I have the option to just minimize. Otherwise I'm scrolling a ton w all the sign ups."
3. **A canceled 105 says which day and time.** "If player cancels 105, indicate which 105 day and time."
4. **"Register here" under the child's name.** Built: the child's row on My Children reads "Waiver signed, register here" once the waiver is signed (website and app).

## v2 and beyond

### The dream, in Tara's words (2026-09-12, relayed by Alex)

Logged exactly as Alex wrote it, so the direction is never paraphrased away:

> rn they use 500/yr for reservemycourt.com to reserve courts, and for now they
> use that but we'd LOVE to someday integrate that into the app, then we could
> white label sell this to many other clubs ... - she said we can sign up and
> tara will approve me as an FXE member so I can play around with it
> ^she said the DREAM is having everything on the app: pay for treats, barcode
> to scan when you enter the pool to scan it, buy merch on the app, reserve
> pool cabana for $150 for a bday, etc etc like truly comprehensive - then this
> would TRULY be amazing to go to other clubs

What that means for how we build now: keep the club, not the tennis program,
as the unit the schema can grow into (accounts and payments already are
club-level; clinics are one product line). Court reservations stay on
reservemycourt.com ($500/yr) until v2; Alex can get an FXE member account
there to study it. Tara raised it again, group text 2026-11-05: *"maybe we should also have the court reservation system within the app as well. Don't wanna rush anything."* (checklist J6) White-labelling later means nothing FXE-specific hard-coded
where a setting would do (the payment instructions, the club name, the logo).

### Tara's ask: FXE and Volee together (2026-10-16, group text, relayed by Alex)

Alex: *"shes talking about now integrating volee with the FXE app, like having
a tab or smth in FXE that will take you to volee, we want them to be
together"*. No checklist row; the shape is not decided. Volee is John's released
app on its own Supabase project (CLAUDE.md: FXE is not Volee); both store
NTRP as `numeric(2,1)` on purpose, so a rating already crosses untranslated.
Three depths, cheapest first:

1. **A door (days):** a Volee tab or Home row that opens the Volee app if it
   is installed and its App Store page if not. No shared data, no new
   account. Works under any developer account. Needs Volee's App Store link
   and URL scheme from John, and Tara's words for the label.
2. **One sign-in (weeks):** one account for both. Needs both apps on the
   same Apple team (App Groups / shared keychain) and an auth bridge between
   the two Supabase projects, so it depends on the Volee-transfer decision.
3. **One app (a rebuild):** Volee's features inside FXE. Not before the
   2026-11-06 launch.

Decision 21 (three tabs, no Community tab) is hers and this would revise it;
her most recent word wins, recorded in a decision when she picks a depth.

### Kat's ask: white label, multi-tenant (2026-10-12, group text)

> What would it take to make FXE a white label multi tenant app? Meaning- I
> want pros to be able to download, set up and manage clinics/lessons and give
> me canned reporting. Also, allow payment integrator of choice.

Tara: *"This is the breakthrough"*. No checklist row; nothing below is decided.
**John chose a separate copy per club on 2026-12-30 (decision 0074)**; the
shared app below is the other way, kept for its cost:

1. **A `clubs` table and `club_id` on every row** (25 tables today). Every RLS
   policy, owner-rights view and RPC (125 functions) gains "and it is my club";
   `is_admin()` becomes "admin *of this club*". This is the whole job, and the
   probe suite is what makes it safe: `information_hiding.sql` and the attack
   probes get a second club and assert nothing crosses.
2. **One app, a club code to join**, not one App Store build per club (Apple's
   guideline 4.3 rejects template clones). Branding (name, logo, colours,
   Tara-style copy) moves from `Brand.swift` and `app_settings` into a per-club
   row.
3. **Self-serve setup for a pro**: create a club, become its admin, invite
   players. Today the first admin is made by hand.
4. **Payments: Stripe Connect first**, each club its own connected account, so
   money never passes through us. "Integrator of choice" means an adapter
   layer behind `stripe-charge`; worth building only when a second provider is
   actually asked for.
5. **Canned reporting**: the board report and Money tab per club, plus a
   cross-club view for whoever runs the platform.
6. **Lessons** are a new product line (private 1:1 booking), not a clinic
   setting.

**Wayne's suggestion (call of 2026-10-19, Alex's notes):** one code base,
branding from a JSON file, and one App Store app per club built from it, the
way the Kroger and Harris Teeter apps are one code base with different looks;
clubs subscribe monthly instead of buying an app; all under one developer
account (Volee's, so it drives back to Volee, or a DBA to keep it hidden).
Alex's conclusion then: probably keep it under Volee, with a new
`dev@voleeapp.com` address. **The catch to settle before choosing it:** Apple's
guideline 4.2.6 rejects apps made from a commercial template unless the
content's owner submits them, and says template services should not submit
for their clients. Kroger and Harris Teeter work because one company owns
both brands. So "one app per club, all under our account" is the shape most
likely to be refused, and the safer shapes are item 2 above (one app, a club
code) or each club submitting its own branded build. The JSON-branding part
fits either way: it is what item 2's per-club row would hold.

Rough size: items 1 to 3 are a few weeks of focused work after launch, and
should start with a decision record and the second-club probes, not code.
Do not start before 2026-11-06.

**Kat's order of operations (group text, 2026-10-29)**, after Tara asked
for a quick update:

> Yea. We should make a short list of critical items. Order of operations
> for the next few weeks/months:
>
> 1. Launch FXE officially
> 2. Volee critical path items documented & discussed with delivery date.
> 3. Approx 3/4 weeks post launch, add volee to FXE
> 4. Plan FXE white label (+wayne)((with volee))
> 5. Based on # 4 decide launch strategy for WL FXE/volee

Earlier in the same thread, on the Volee side: *"we only do the FXE changes
rn that are in the note. So we aren't pushing one off fixes."* Item 3 is
Tara's 2026-10-16 ask above; item 4 is this section.


Also for v2: multiple admins, reminders for unanswered invitations, schedule
conflict warnings, advanced player search, multiple locations.

---

## Parked: raised but not scheduled

Parked is not rejected; it means nobody has decided when.

| Idea | Raised | Note |
|---|---|---|
| **A basketball coach who wants an app** | 2026-11-04 | Tara, group text: *"Think I found you guys a basketball coach looking for an app. His will be even more simple than mine. He's in no rush"*. A lead for the white-label work below, after launch |
| **Ask members for App Store reviews** | 2026-11-05 | Tara, group text: she will message everyone on the app *"in a weeks time"* (about 2026-11-12). Apple's own rating prompt is built (ReviewPrompt.swift, PR #126, in 1.0.2) |
| **Guests: a member brings a friend** | 2026-09-22 (question 72) | Parked by Tara, 2026-10-12 (question 95, decision 0040): *"Until this becomes an issue, none of the above. If someone brings a guest, I hope the guest gets the app and this isn't ongoing."* Asked again in the group text of 2026-10-29 (*"What if I wanted to add a friend that I pay for?"*); Kat called it an edge case for later, and Tara: *"So only I can add someone correct? Ya agree this isn't an issue yet."* (She can: `place_player`, decision 3.) A guest gets the app like anyone. When it comes back, the design is in `docs/archive/guests.md` (rows below). Built 2026-11-07 as decision 0052 (Tara, question 144): a first and last name on one clinic, never charged or notified; Tara collects. |
| Guests, path 1: Invite a friend sends the app | 2026-09-28 (question 72) | Superseded by 0052. The friend signs up as a non-member with their own card and waiver. Needs the install link (checklist I6) |
| Guests, path 2: Tara writes the friend in, billed to the member at the non-member price | 2026-09-28 (question 72) | Superseded by 0052. A guest is a `players` row owned by the member's account with an `is_guest` flag; a `guest_requests` row like a late request; Tara's approval places them with `place_player`. Her sentence for the member is recorded (question 93): "Your card will be charged for your guests clinic rate". Open design point: a guest who never installs the app never signs the waiver |
| Analytics: an `events` table, no third-party SDK | 2026-08-15 (Kat's list) | Whether her "tagged / tag spec / what tool" meant release tags or analytics tagging is unresolved (`docs/kat-due-diligence.md` row 8). If analytics, it is a Tara question first (what she wants to know) and a privacy line in the policy second |
| UTR / USTA APIs | Kat's list | Never explored; the NTRP scale is self-reported. A Tara question before any integration |
| Recording Tara's calls and FaceTimes so the transcript reaches the model | 2026-08-15 (Alex) | A consent and storage question before it is a feature |
| The model texting Tara directly during the day | 2026-08-15 (Alex) | The answer is the relay through Alex (hard rule 14) until she asks for it |
| Holiday mornings: does registration still open at 8:00 on Christmas Eve and Christmas Day? | 2026-08-10 | Short weeks are settled (question 50, decision 0013); the holiday morning is question 171, answered 2026-12-22 for Christmas week 2026 only ("a one-time thing"): a week's times are changed with Sign-up times on the laptop |
| Category field | 2026-08-02 | She was unsure what it meant and said no filtering is needed. Column exists, deliberately unindexed, no UI |
| Saturday clinics | 2026-08-02 | Settled by decision 0013 (question 49): "Yes. But no Saturday clinics." The Sunday-to-Saturday week stands; Saturday is theoretical |

### Practices and tools (from `docs/archive/practice-ideas.md`, 2026-09-26)

Alex: *"can we use jev?? + other ideas to be catching up w all the new
tools/workflows/be best SWE as possible??"*

| Idea | Note |
|---|---|
| Jev, a small model for yes/no decisions (copy gate chrome-or-voice, "does this diff touch a hard rule?") | Not now. Every rule here is enforced by a deterministic check, and a model's yes/no is weaker evidence than those (hard rule 12); it would also send code to another vendor. Revisit after launch if the copy gate's false alarms become a chore |
| A screenshot tour as a UI test: one XCUITest that walks every screen and keeps a PNG of each | Kat and Tara would review every screen from one folder after each build. Only the pro flow keeps screenshots today (`FXETennisUITests/ProFlowUITests.swift`) |
| Crash and error reporting | Checklist D6. MetricKit reports into `app_diagnostics` (decision 0035), merged in build 12 (PR #97) |
| Tighter branch protection on `main` (no admin bypass, hosted smoke required) | Checklist G6 |
| A git tag per TestFlight build | built: v0.1.0-* for TestFlight builds, v1.0.x for App Store uploads (1.0.1's builds 13 and 14 have none). The rule is checklist C10 |
| Supabase Pro (no pause, point-in-time recovery, $25 a month) | Checklist D3 |
| Dependabot | built: `.github/dependabot.yml` opens update PRs; security alerts are a GitHub setting (checklist G6) |
| Post-compaction replay of Alex's last prompts | built (`.claude/hooks/session-start.sh`, 2026-09-23) |
| The hosted signed-out smoke test in CI | built (`scripts/hosted-smoke.sh`, 2026-09-22) |
| Doc claims, paths, inventory and status checked in CI | built (`scripts/check-doc-claims.sh` and its siblings, from 2026-09-13) |

---

## Deliberately not doing

Saying no is a decision too, and these keep coming back if they are not written
down.

| Not doing | Why |
|---|---|
| In-app purchase for clinic fees | Apple does not require IAP for real-world services. Stripe direct is allowed and keeps Apple's cut off the top |
| A CMS | There is no managed content. Clinic descriptions live on the clinic |
| Auto-promoting from the Waitlist | Tara picks every player. This is the product, not a limitation |
| Auto-expiring invitations | Same reason. She cancels one by hand if she wants it back |
| Showing players anything about capacity or other players | The hard rule the whole schema is built around |
| Roster-only players with no account | Considered 2026-08-02, rejected: *"everyone should make an account"*. Guests (decision 0052) are the narrow exception: a name on one clinic, not a player. |

## Tara, 2026-12-26 (relayed by John)

- **Elite is a hybrid.** *"Elite juniors needs to be changed (sorry) elite will
  be a hybrid of adult and junior. So.. they can sign up for the session or
  members get first dibs Thursday 8am - Friday noon for the following week to
  drop in to elite. At noon Friday, nonmembers can drop in for the following
  week."* This replaces "Elite by the day only" (decision 0063 §5) and is
  decision 0071. The rest is questions 218 to 220.
- **Juniors on her phone.** *"I don't see juniors on my phone, only pc. If
  possible def need to see juniors on my phone"*. Manage > Juniors
  (`AdminJuniorsView.swift` in `docs/architecture.md`).
- **The phone's counts stopped at Tuesday.** Fixed in 1.1.3
  (`docs/changelog/2026-12-26-phone-counts-and-221-live.md`).

## Tara, 2026-12-27 (by text to Alex)

- **Junior Elite and Elite: sign up first, she answers after.** *"let them sign
  up and then allow me to say yes, they can come in or no, they cannot. Don't
  call it a waitlist, maybe just call it Tara will confirm your spot in the
  clinic momentarily."* Decision 0073, question 226; the app's half is
  checklist J14.

## Tara, 2026-12-28 (by text to Alex)

- **Yellow takes age 8, and still reads 10+.** *"Yellow Tuesday and Thursday -
  have the filter be age 8 (even tho it says age 10+)"*. A program now has the
  ages that decide and, beside them, the ages parents see (20261228000011).
- **A parent's Home lists their children's clinics too.** *"Parents that play
  and have kids under their home screen, I'd like them to see a list of what
  their kids are doing and what they're doing instead of going back to the
  profile and clicking on my children"*.
- **The drop-in days are tapped by mistake.** *"There's confusion with people
  clicking on the days under drop-in and not registering for the clinic."*
- **A pro's long message is cut short.** From one of her pros: tapping the
  notification opens the clinic, which does not show a pro the message. The
  whole text is under the bell on Home until then.
