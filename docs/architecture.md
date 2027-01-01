# FXE Tennis: Architecture

The one document to read before touching this system. Written for a product
manager or a new engineer who needs to understand what FXE Tennis is, how it is
built, and, just as important, what is deliberately not built yet.

Regenerated 2026-09-01 from the live schema, the file tree, and the probe
suite; refreshed by hand 2026-09-12 after the docs audit (payments, the
ledger, the 4-hour cancel, push groundwork, and every count); refreshed again
2026-10-12 (hosted state, decisions 0037 to 0040) and 2026-12-23 (juniors,
the plan, the enums, where capacity is decided). The previous
version (2026-08) predated sign-up, the admin tab, the live web admin, late
requests, templates and the explicit-grants work. Where this
document and the code disagree, the code wins and this file gets fixed; the
changelog in `docs/changelog/` is the day-by-day record.

This file describes the system as it is. What is left to do lives in
`docs/launch-checklist.md` (work) and `docs/backlog.md` (bugs); a
row ID like "checklist C3" points there instead of restating a status here.

> This is **FXE Tennis**, a clinic-registration app for a single tennis pro
> (Tara) and her members. It is a separate product from Volee. Where a design
> choice was learned from Volee it is noted, but the two share no code and no
> database.

---

## 1. What FXE Tennis is

Tara runs weekly tennis clinics at a member club. Until now she ran them from
text messages, a spreadsheet, and a handwritten court sheet. FXE Tennis replaces
that notebook.

A **player** browses the clinics coming up, registers, and either lands a spot
(`You're In!`) or joins the **Waitlist**. Tara, the **admin**, builds
the weekly schedule, decides who comes off the Waitlist, assigns courts, sends
clinic messages, and reconciles who has paid. The app manages information; Tara
manages tennis. Nothing is ever auto-promoted off the Waitlist: she picks every
player by hand, on purpose.

The product has four surfaces on one backend:

- **The player iOS app** (SwiftUI). Section 4.
- **The admin tab inside that same app**, for what Tara does standing on a
  court: rosters, invitations, courts, paid, reminders, late requests, the
  player directory. Section 4.
- **The web admin**, a static page for the laptop half of her week: building
  clinics from templates, Action Needed, Money, and the same directory. Live
  at `fxe-tennis-admin.vercel.app`. Section 8.
- **The members' website** (`web/play/`, decision 0043): the player side for
  members without an iPhone, at `/play/` on the same deploy and at
  `fxeclinics.com`. Section 8.

Everything of consequence, every rule about who can see what and who can do
what, lives in the Postgres database, not in any client. That is the single
most important thing to understand here, and it is section 5.

---

## 2. What exists, at a glance

| Area | What exists |
|---|---|
| Postgres schema, RLS, narrow views, RPCs | 156 migrations (`ls supabase/migrations`), the newest `20261231000001_nobody_signs_up_as_admin.sql`; each goes to hosted the day its PR merges. Hosted can be ahead of `main` while a pushed migration's PR is open (93 on 2026-11-27, PR #153); `supabase migration list --linked` is the record | `supabase/migrations/` |
| Security model (explicit grants, revoked base tables, admin gate, anon executes nothing) | Enumerated by probes (section 5) |
| Pricing (member/non-member x 60/90 min), snapshot, revenue report | Section 7 |
| Probe suite: 106 SQL probes and 42 shell probes (races, the API rush, the grants list and Supabase's own linter); the suite prints its own total | Runs in CI on every pull request and every merge to main (section 9) |
| iOS: sign-in, sign-up with profile, the waiver step, password reset, three tabs | In the app |
| iOS: browse by week, per-viewer pricing, register / cancel (inside the 3-hour cutoff the full fee applies; the note is optional) / leave pool / respond, closed-clinic "Message Tara", the bell, My Clinics, profile edit, card on file | In the app |
| iOS: a private note for Tara at Register, editable on the player's own live spot until the start (decision 0039) | In the app |
| iOS admin tab: rosters, invite, courts, Came / No-show, per-person Charge after a clinic (decision 0037), Waive and Undo on a late cancel and the red "Late cancellation" flag (decision 0040), the player's note under the name, message audiences, late requests, Action Needed (open disputes too), player directory | In the app |
| iOS pro role: a Manage tab (`ProTodayView`, the week by day, courts on every row; Came / No-show and Late cancel on today's), no waiver or card step (decisions 0025, 0040, 0051) | In the app |
| Web admin: clinic + template CRUD (archive, never delete), rosters, walk-up, courts, per-person Charge, Waive, the late-cancel flag, the player's note, Action Needed, Money with the card ledger, Payouts and dispute alerts, the board report, directory with the Pro box and Reset link, Sign-ups (every account, newest first, with CSV), court sheet, Copy to next week, password reset | Live on Vercel, deployed only by `bash scripts/deploy-web.sh` |
| Nightly `pg_dump` backup + keep-warm | Running since 2026-09-01; encrypted since 2026-09-22 (checklist D10) |
| APNs push delivery | Sender and client both in the code (decision 0008); the keys and vault secrets are set on hosted, and the first push seen on a real lock screen is checklist C3. Client half: permission sheet, registration, `register_device`; since 2026-09-27 also receiving (MVP audit item 12): a push that lands while the app is open shows as a banner and reloads Home, a tap opens its clinic through the same resolver as the bell (`NotificationRouter.swift`), and the icon's number is the bell's count, cleared at sign-out. Checked on the simulator with `tests/push/simctl-push.sh`, which pushes the payload the sender builds. Sender (2026-09-23): trigger `push_on_notification` → pg_net → the `push` edge function → APNs, with `delivered_at` / `delivery_error` on each row, proven against a mock by `tests/push/run.sh`. The function tries three times in two seconds; every five minutes `resend_failed_pushes` (pg_cron, 20270101000001) asks it again for the last hour's rows that failed for a passing reason. Since 2026-09-28 the payload also carries `category: INVITATION` on an invitation (the category the app registers Accept and Decline under, `FXETennis/App/InvitationActions.swift`, 2026-09-28) and `thread-id`, the clinic's id, on every row about a clinic, so the lock screen groups them. The secrets it reads are listed in `supabase/functions/README.md` |
| Stripe card payments | Live since 2026-10-14 (decision 0009; checklist A9, A10): ledger, RPCs, the Stripe edge functions, card screen, `payments_ledger`, per-person Charge (decision 0037), Waive (decision 0040). `stripe-payouts` (Tara's Payouts card) and chargebacks recorded from `charge.dispute.*` webhooks (`stripe_record_dispute`, `admin_money_disputes`), a lost one subtracted from Charged and Collected. Her policy answers are decisions 0012 and 0013. The sandbox-to-live switch was `stripe_cutover_to_live()` (20260927200001), run by migration `20261014000004`, then `20261014000005` set `payments_enabled` and `payments_enabled_at` together; `supabase/seed.sql` puts both back locally and in CI (`golive_state`; procedure in `supabase/functions/README.md`). A card Stripe declines blocks Register and Accept until a card is saved again or a later charge goes through, and says why in Tara's words; her **Resolved** clears a decline from her lists without unblocking the player (decision 0026). Accept also needs a saved card while cards are required, as Register does (decision 0040) |
| A player's clinics as a subscribed calendar | Subscribe in Calendar on Profile, the `calendar-feed` edge function, `calendar_feeds` (decision 0029) |
| Counting opens of the app link and QR scans | The `app-visit` edge function (no JWT, counts only), `app_link_visits`, the count beside Tara's QR link (decision 0031) |
| Crash and hang reports from members' phones | MetricKit on the phone (`DiagnosticsReporter.swift`), `report_app_diagnostic` into `app_diagnostics`, read by an admin through `admin_app_diagnostics`; no third party (decision 0035) |
| A required update, and which version each account runs | `app_settings.min_app_version` (1.0.0, blocks nobody), raised by a one-line migration only for a release players must have; the app compares its version after sign-in and on each return (`AppVersion.swift`) and shows `UpdateRequiredView.swift` instead of the app when below it; `report_app_version` into `app_versions`, counted for Tara by `admin_app_versions` (20261130000005) |
| Juniors / parent accounts | A parent's children, the junior waiver, programs and approvals, sessions, drop-ins, walk-ins and Elite days, in the app, on the members' site and on Tara's laptop (decisions 0057 to 0070; summer camp is not built, `docs/juniors/plan.md`) |
| App Store / TestFlight | On the App Store since 2026-10-28 (decision 0042, checklist C14); on Volee LLC's account since the App Transfer of 2026-11-11 (C12, C2); the current build is in the checklist's State today |

---

## 3. System diagram

```mermaid
flowchart TD
    subgraph ios["iOS app  -  SwiftUI, iOS 17"]
        views["Views (player + admin)"]
        session["SessionStore"]
        repos["Repositories / AdminRepository"]
        views --> repos
        session --> repos
    end

    subgraph web["Web admin  -  static HTML + supabase-js, Vercel"]
        page["index.html, reset.html, review.html, sheet.html; play/ (members' site)"]
    end

    repos -->|"supabase-swift, publishable key + JWT"| supa
    page -->|"supabase-js, same key, same RPCs"| supa

    subgraph supa["Supabase project amnaxvznkadkgzdxzegw"]
        auth["Auth  -  issues JWT (sub = auth.uid)"]
        subgraph pg["Postgres 17 + Row Level Security"]
            vws["Narrow views<br/>clinics_public, my_registrations, my_clinic_messages, my_news<br/>clinics_admin, registrations_admin, templates_admin, revenue_*, payments_ledger"]
            rpc["SECURITY DEFINER RPCs<br/>every write in the system"]
            tbl[("Base tables<br/>no client grants except SELECT on accounts, players, app_settings, late_requests,<br/>and by column on notifications, payments, level_approvals")]
            vws --> tbl
            rpc --> tbl
        end
        auth -.->|"auth.uid() read by is_admin() / owns_player()"| pg
    end

    edge["Edge functions (Deno, service_role)<br/>stripe-setup-intent, stripe-webhook, stripe-charge, stripe-payouts, delete-account, review-submit, push, admin-reset-link, calendar-feed, app-visit,<br/>clinic-photo-upload, clinic-photo-purge"]
    edge --> pg
    gha["GitHub Actions<br/>probes, browser tests, Stripe pipeline (mocked), push pipeline (mocked), iOS build + tests,<br/>copy gate, secret scan, migration immutability, doc paths, nightly backup"] -.-> supa
```

The phone and the web page are two clients of one API. Postgres cannot tell
them apart and does not need to, because it never trusts the caller.

---

## 4. The client (iOS app)

Tara's two AI-made mockups live in `media/` (`FXE 1@2x.png`, `FXE 2@2x.png`, with PDFs). They are a style guide, never a spec (CLAUDE.md, "On the wireframe mockups"); there are no wireframes of the screens as built, and no screenshot set is kept per release (roadmap, Practices and tools).

SwiftUI, deployment target **iOS 17.0**. iPhone only for v1. Two dependencies
(`project.yml`): **supabase-swift** (2.41.1, pinned), configured for the
*implicit* auth flow because the password-reset email must be finishable in a
browser on another device (PKCE binds the one-time code to the device that
asked); and **stripe-ios**, PaymentSheet only, so a card number never touches
our code. Light appearance is forced at the root; the palette has no dark
variant.

### Project generation: XcodeGen

The `.xcodeproj` is **generated** from `project.yml`, never hand-edited and
never committed. `xcodegen generate` globs `FXETennis/`, so a new `.swift` file
is picked up with no "add to target" step. CI regenerates on a fresh clone, so
a broken `project.yml` fails there first.

### Layering

```
FXETennis/
├── App/
│   ├── FXETennisApp.swift       @main; RootView switches on session.phase; forces .light;
│   │                            returning to the app refreshes the session (scenePhase)
│   ├── Session.swift            SessionStore: auth, account, activePlayer, isAdmin,
│   │                            signUp → create_my_account, password reset; skipsPlayerSteps: an admin
│   │                            or a pro never sees the waiver or card step (decision 0040); a failed load keeps
│   │                            who you are (no answer is not "no profile"), `.loadFailed` at launch;
│   │                            reopen(.waiver / .card) when register_for_clinic refuses;
│   │                            a generation counter drops a load that outlives a sign-out,
│   │                            and a load with the stored session gone signs out (unit-tested)
│   ├── PushRegistrar.swift      client half of decision 0008: permission (once, Tara's line),
│   │                            APNs registration, token → register_device; sends nothing.
│   │                            PushAppDelegate is also the notification center's delegate:
│   │                            banner + Home reload in the foreground, taps to the router;
│   │                            setBadge / syncBadge keep the icon at the bell's count;
│   │                            no banner while signed out; the icon cleared after sign-out;
│   │                            registers the INVITATION category at launch and hands its
│   │                            Accept / Decline to InvitationActions
│   ├── NotificationRouter.swift where a tapped notification goes, bell and push alike:
│   │                            'clinic' or 'registration' → my_registrations or, for Tara,
│   │                            registrations_admin → the player's clinic page or hers;
│   │                            a parent's program or drop-in request → her Action Needed;
│   │                            the push-tap sheet (pushTapRouting), which keeps a tap pending
│   │                            while another sheet is up and marks it read once shown
│   ├── InvitationActions.swift  Accept and Decline on the invitation push itself (2026-09-28):
│   │                            only those two buttons answer (hard rule 2), in the background,
│   │                            through respond_to_invitation; the row read and the icon synced;
│   │                            a changed invitation gets Tara's "beat you to the punch" line, no
│   │                            signal (or no answer within 20 s) the connection line, as a
│   │                            notification that opens the clinic; nobody signed in hands the
│   │                            push to the app (unit-tested)
│   ├── RegistrationReminders.swift the notification-center half of "Remind me": set, cancel, what
│   │                            is waiting; reconciled with each fresh clinic list (Home, Clinics),
│   │                            dropped by the clinic page once she holds a spot; all removed at
│   │                            sign-out and when a launch finds the session ended by the server
│   ├── NextClinicIntent.swift   "Hey Siri, when's my next clinic?": the App Intent and its phrases, run
│   │                            in the app's process through ClinicsViewModel (snapshot when offline)
│   ├── DiagnosticsReporter.swift crash and hang reports (decision 0035): a MetricKit subscriber started
│   │                            at launch; each crash, hang, CPU, disk-write and launch diagnostic goes to
│   │                            report_app_diagnostic, payload cut to valid JSON under 60 KB; rows wait in
│   │                            Application Support (not backed up) until signed in and online; shows,
│   │                            blocks and logs nothing (unit-tested)
│   └── AppEnv.swift             DEBUG vs release: local stack vs hosted, reset URL
├── Data/
│   ├── SupabaseClient.swift     the one client (URL + publishable key, implicit flow); supabaseProjectURL for the calendar link
│   ├── Repositories.swift       player reads/writes: Clinic, Registration, News, Profile
│   ├── PaymentsRepository.swift asks stripe-setup-intent for what PaymentSheet needs; that is all
│   ├── JuniorsRepository.swift juniors phase 1 (decision 0061): my_children, add/update/remove_my_child, current_junior_waiver,
│   │                            accept_child_waiver, list_junior_programs, my_program_approvals, request_program_approval;
│   │                            phase 2 for parents (decision 0063): junior_sessions_for_child, my_junior_bookings,
│   │                            junior_sign_up, junior_request_dropins, junior_cancel_dropin, junior_cant_attend
│   ├── Snapshot.swift           instant open (decision 0028): the last good answer per signed-in person,
│   │                            shown at launch and refreshed behind; removed at sign-out (unit-tested)
│   ├── SavedMessagesRepository.swift Tara's saved messages (decision 0030): list, save, remove,
│   │                            three admin-only RPCs
│   ├── EndedLogin.swift         the login Sign Out is ending: a launch after the app was closed mid sign-out
│   │                            finishes it, and a late token refresh cannot store it again (unit-tested)
│   ├── AnswerDecoder.swift      every answer from the database is read here; one this version cannot read is
│   │                            reported once per build with where it stopped, never the answer (unit-tested)
│   ├── LatestLoad.swift        overlapping loads of one screen: for each thing read, the last one started that answered wins (unit-tested)
│   ├── ServerRefusal.swift     a refused action on Tara's or a pro's screens, by its exact code, in words
│   ├── AdminRepository.swift    every admin RPC + the roster/late-request/notice models, the money
│   │                            models (MoneyClinic, MoneyDecline, MoneyDispute) and Stripe's decline codes in words
│   ├── AdminJuniors.swift       Tara's junior sessions on her phone: the rows of admin_junior_sessions,
│   │                            admin_junior_session_days and admin_junior_session_roster, which sessions, classes
│   │                            and drop-ins show and in what order, and the laptop's words; a count the server
│   │                            did not send is said, never drawn as 0 (pure, AdminJuniorsTests.swift)
│   ├── ClinicExtrasRepository.swift Tara's clinic page beyond the roster (1.0.3): guests (0052),
│   │                            the clinic's price and rain half (0053), one player's price and the
│   │                            105 rounds (0054, clinic_rounds also read by a pro; a pro sets them in
│   │                            the week from clinic_round_people, 0056); Rounds and
│   │                            DollarsInput are pure and unit-tested (ClinicExtrasTests)
│   ├── PlayerContact.swift      the phone under the name on Tara's Player page (1.0.3): the account's
│   │                            holder and phone through players.account_id, admin-only by RLS; whose
│   │                            number it is in words, and the sms:/tel: links (pure, unit-tested)
│   ├── ProRepository.swift      a pro's calls (decision 0025): pro_week (the week, 20261107000002;
│   │                            pro_today stays for 1.0.x), pro_assign_court, pro_set_no_show,
│   │                            pro_mark_late_cancel; the writes return nothing; the juniors week
│   │                            (pro_junior_week) and its Came / No-show (pro_set_junior_no_show,
│   │                            decision 0068); a clinic's messages with photos (pro_clinic_messages)
│   ├── ClinicPhotoRepository.swift photos on a clinic's message board: the JPEG to clinic-photo-upload, and the
│   │                            picture back with the person's own login (never a signed link), kept in memory by
│   │                            account and forgotten at sign-out; a 404 is "Photo removed" (ClinicPhotoTests.swift)
│   └── RequestFailure.swift     what a request met, by URLError code, HTTP status or Postgres code:
│                                unreachable / rate limited / cancelled / an answer; a PostgrestError
│                                with no code is the gateway, so unreachable (unit-tested)
├── Models/
│   ├── CoreModels.swift         Codable mirrors of the views (no hidden columns exist here)
│   ├── CardDecline.swift        a declined card in the player's words: "Declined: " + Tara's approved label;
│   │                            lost, stolen and fraud as a plain "Card declined", as Stripe asks (pure, unit-tested)
│   ├── CancelPolicy.swift       decision 0010: is this cancel inside cancel_cutoff_hours? (pure, unit-tested)
│   ├── NextClinic.swift         the answer Siri gives: the soonest clinic held, its club-time day and the status words (pure, unit-tested)
│   ├── CalendarFeed.swift       "Subscribe in Calendar" (decision 0029): the webcal link from the project URL
│   │                            and the account's token; only the server's token shape becomes a link (pure, unit-tested)
│   ├── ClinicNote.swift         decision 0039: the note box for Tara (offered when, trimmed, 300 scalars; pure, unit-tested)
│   ├── ClinicPhoto.swift        a picked picture as the server takes it: upright, 1600 px at most, a JPEG under
│   │                            1 MB, nothing of the original file kept (pure, unit-tested)
│   ├── PhotoDraft.swift         the photos on a message not sent yet: uploaded at Send, and a second Send does
│   │                            not upload again or send the message twice (unit-tested)
│   ├── SignUpClose.swift        when Tara may move a clinic's close, and why not: after the start, before it
│   │                            opens (pure, unit-tested)
│   ├── ClinicCalendarEvent.swift "Add to Calendar": offered while You're In! before the start; the
│   │                            name and times in America/New_York, and nothing in location, URL
│   │                            or notes, hard rule 1 (pure, unit-tested)
│   ├── SavedMessage.swift       one saved message, and when Save this message is on: 1 to 1000
│   │                            characters after trimming, counted as Postgres counts (pure, unit-tested)
│   ├── NTRPRating.swift         the USTA scale for the "?" explainer
│   ├── NotificationCopy.swift   the one notification this phone writes itself (RegistrationReminder, #10) and
│   │                            how NextClinic reads a day, date and time; the server writes the rest
│   ├── PrivateNoteDraft.swift   Tara's private note as her Player page edits it: a note that did not load cannot be saved over (pure, unit-tested)
│   ├── PlayerHistory.swift      decision 0027: admin_player_history's row and its line, "12 played ·
│   │                            1 no-show · 2 late cancels" or "New", for the Pool rows and the
│   │                            player page (pure, unit-tested)
│   ├── ProJuniors.swift         a pro's juniors rows, pro_junior_week()'s columns one for one; grouped
│   │                            into classes, children coming apart from Requested and Canceled;
│   │                            Came / No-show on today's class once started (pure, unit-tested)
│   ├── ProToday.swift           a pro's rows, pro_today()'s columns one for one; grouped into
│   │                            clinics in court order and New York days ("Today", "Tomorrow",
│   │                            "Wednesday, Nov 11"); when Late cancel is offered; the server's
│   │                            refusals in words that never mention money (pure, unit-tested)
│   ├── LevelApproval.swift      decision 0048: what a clinic page offers a player below the level
│   │                            in its name (Tara's sentence and button, or Register), her words
│   │                            for the label and the profile line (pure, unit-tested)
│   ├── Juniors.swift            decision 0061: Child, JuniorProgram, ProgramApproval, what a child's page offers per program,
│   │                            each server refusal's one line, date-only birthdays that never move a day (JuniorsTests.swift)
│   ├── JuniorSessions.swift     decision 0063, parents: JuniorSession and JuniorBooking as the RPCs return them (no cap,
│   │                            no count), the one thing a session offers, drop-in dates offered, Can't Attend dates, the
│   │                            family's bookings, the members' site's words on Charlotte's clock, each refusal's line and
│   │                            where it sends the parent (pure, JuniorSessionsTests.swift)
│   ├── JuniorClinics.swift      launch checklist J8, parents: a child's Elite days (JuniorClinic as junior_clinics_for_child
│   │                            returns it), the one thing a card offers, the chip, the late cancel, each refusal's line
│   │                            (pure, JuniorClinicsTests.swift)
│   ├── ReplyToTara.swift        Reply to Tara under her messages (bell, clinic page): an email to her
│   │                            address with her message quoted; Contact Tara's address (pure, unit-tested)
│   ├── ClinicFull.swift         Tara's "Your clinic is full (25/25). Are you sure..." question
│   │                            before an invite, Move In or Add guest, counting guests, and the
│   │                            invite refusals in words (items 5 and 11 of her 11-06 list; pure, unit-tested)
│   ├── ReviewPrompt.swift       Apple's rating popup: after a second You're In! or later, once per
│   │                            app version, never in UI tests (pure rule, unit-tested)
│   ├── AppVersion.swift         the required-update gate's comparison: number by number (1.0.10 above
│   │                            1.0.9, a missing part is 0), anything unreadable blocks nobody; the
│   │                            bundle version, FXE_FAKE_APP_VERSION in DEBUG only (pure, unit-tested)
│   ├── RegistrationMoments.swift when a clinic's registration changes on its own (opening, close,
│   │                            start), for TimelineView redraws; `door`: what the clinic page
│   │                            and card offer someone not registered (pure, unit-tested)
│   ├── RegistrationReminder.swift "Remind me": goes off at this player's opening (member_opens_at
│   │                            or public_opens_at), Tara's notification 10 verbatim, a tap opens the
│   │                            clinic; what to move or drop when a list loads (pure, unit-tested)
│   └── ServiceWeek.swift        Sunday-in-New-York week math for grouping (pure, unit-tested); ClubTime, the app runs in Charlotte time (decision 0038, ClubTimeTests.swift)
├── Resources/
│   ├── Club.swift               this club's name, coach, links and colors, written by scripts/apply-club.py;
│   └── Brand.swift              tokens: navy / cream / court / brass, type, spacing, the gator mark;
│                                type scales with Larger Text through UIFontMetrics (unit-tested)
└── Views/
    ├── AuthView.swift           sign in, create account, forgot password
    ├── CompleteProfileView.swift name, phone, membership and gender questions, rating (after sign-up)
    ├── GenderQuestionView.swift the gender question, asked once of anyone who signed up before it (decision 0044)
    ├── NotificationPermissionView.swift shown once after the profile exists, before iOS's own dialog;
    │                            Tara's Screen-3 sentence, two equal buttons
    ├── MainTabView.swift        Home, Clinics, Profile, plus Manage for an admin (AdminClinicsView) or a pro (ProTodayView)
    ├── HomeView.swift           the front page (decision 0015): My Clinics on top, then what is open for
    │                            registration while fewer than two are yours, else the one blue button; the bell
    ├── NotificationsView.swift  what the bell opens: rows the RPCs wrote, newest first, mark read;
    │                            a row opens its clinic through NotificationRouter, and while open
    │                            the list takes tapped pushes and reloads when one lands
    │   (NotificationPermissionView.swift also holds NotificationsOffLine: the standing line on Home while permission is denied)
    ├── MyClinicsView.swift      the clinics I hold a live registration in, grouped by week, with chips,
    │                            then Past: what I played and what it cost me (my_past_clinics)
    ├── MyChildrenView.swift     Profile → My Children (decision 0061): the parent's children with age and waiver status,
    │                            Add a Child, Programs, then Bookings (sessions and drop-ins still to come, decision 0063);
    │                            JuniorsModel shares children, programs, approvals, bookings and each child's sessions
    ├── ChildDetailView.swift    one child: birthday and Edit, the waiver (Sign the waiver, or "not available yet"),
    │                            Sessions (ChildSessionsSection), Clinics (ChildClinicsSection, J8), the programs inside the child's ages (decision 0065)
    │                            with Request Approval where she must approve, Remove child; ProgramSummary draws a program
    │                            card (its name on its colour, the ages large, the description behind Details)
    ├── ProgramColor.swift       decision 0065: a program's ball colour read from its name (red, orange, yellow, green;
    │                            navy otherwise), with its text colour
    ├── ChildSessionsSection.swift a child's sessions (decision 0063): dates, times, days off, the child's two prices, one
    │                            action (Register for Session behind a confirm, the opening, Drop-in only, approval first,
    │                            closed), Request Drop-In with each asked date's chip and Cancel, You're In! with Can't
    │                            Attend; a card refusal opens the card step with Tara's juniors sentence; DropinChip
    ├── ChildClinicsSection.swift a child's Elite days (J8): program, day, times, the child's price, one action (Register,
    │                            Accept/Decline, Leave Waitlist, Cancel with Tara's late sentence, approval first, the
    │                            opening, closed), the adult clinic's calls with the child as the player
    ├── ChildFormView.swift      Add a Child / Edit Child: names and a birthday wheel; Save waits for a chosen birthday
    ├── ChildWaiverView.swift    the parent/guardian waiver signed for one child, the adult mechanism (decision 0013 §4)
    ├── JuniorProgramsView.swift Tara's programs, read only, before any child or card
    ├── ClinicsView.swift        the list, grouped This week / Next week / Week of …
    ├── ClinicDetailView.swift   register / cancel / leave pool / respond, confirmations,
    │                            "Message Tara" once the clinic has closed; Add to Calendar under
    │                            You're In!, Remind me before the opening; the note box for Tara above
    │                            Register and on her own live spot, Save when changed (ClinicNote,
    │                            decision 0039); a success haptic when a registration lands, a warning
    │                            when it is refused
    ├── ClinicExplainerSheet.swift the "?" sheet (Tara's descriptions + the 105 definition)
    ├── ProfileView.swift        the player's own details, My Children (decision 0061), Subscribe in Calendar (decision 0029), Payment method (only while payments are on), version, sign out, Delete my account
    ├── EditProfileView.swift    name, phone, rating; membership shown as Tara's to correct
    ├── CardOnFileView.swift     the permission box (their words), the card as •••• 4242 with its decline under it ("Declined: Insufficient funds (NSF)", CardDecline), or Add a card → Stripe's PaymentSheet; after it, CardSavePoll waits about 30 s for the webhook's summary (for a declined card, for the decline to clear), then Refresh
    ├── CardStepView.swift       the card screen with a Close, opened when Register or Accept (or a junior session sign-up
    │                            or drop-in request, then with Tara's juniors sentence, CardPolicy) is refused for no card or a
    │                            declined card (no longer an onboarding step since decision 0041)
    ├── Components/BrandHeader.swift the straight navy header with the green line, the Wordmark, NavRowLabel
    ├── Components/CourtBackdrop.swift Tara's court photo under a porcelain wash, behind the main screens
    ├── Components/AccountExitFooter.swift Sign out and Delete my account (Profile's dialog) at the foot of
    │                            every onboarding step: the profile form, the waiver, the can't-load screen
    ├── Components/ReloadOnForeground.swift ReloadThrottle and .reloadOnForeground: screens reload when
    │                            the app returns, at most once per 30 seconds (unit-tested)
    ├── Components/AddToCalendarSheet.swift Apple's New Event editor (EventKitUI), prefilled by
    │                            ClinicCalendarEvent; runs outside the app, so no calendar permission
    ├── Components/StatusChipMotion.swift the status chip changes over 0.35 s, a crossfade only under
    │                            Reduce Motion, and leaves at once when it goes (unit-tested)
    ├── Components/SavedMessagesControls.swift Message Players' Saved menu (choose fills the box; a
    │                            Remove submenu) and Save this message, with SavedMessagesModel (decision 0030)
    ├── Components/ActionFailures.swift a tap on a row that did not go through, on Tara's and a pro's
    │                            screens: named, at the bottom, until closed or until that row goes through
    ├── Components/NameSearch.swift search by name as she types, shared by the directory, the invite sheet
    │                            and Add Walk-In; "nobody" only after an answer
    ├── Components/UnsavedGuard.swift a sheet with unsaved words does not swipe away; Cancel asks once, and is off while it sends
    ├── Components/LoadingPlaceholders.swift the list's shape instead of a spinner on a first load (cards on
    │                            Clinics and My Clinics, rows on Home); a slow fade, none under Reduce Motion
    ├── LoadFailedView.swift     signed in but the profile could not load: the connection line, Try again, Sign out
    ├── UpdateRequiredView.swift this version is below app_settings.min_app_version: the logo, one line, Update (App Store); replaces the app
    ├── WaiverView.swift         Tara's waiver, her checkbox sentence, the typed legal name; gates the app until signed;
    │                            Try again when it fails to load, Sign out / Delete at the foot
    ├── AdminClinicsView.swift   Manage: Action Needed (a level request with Approve and Decline (0048); per
    │                            clinic, N waiting on a reply and N on the Waitlist, each opening it; late
    │                            requests, cancellations and replies; a clinic ended and not charged yet, a declined
    │                            card, each opening its clinic, the card with Resolved beside it;
    │                            an open dispute, opening Stripe;
    │                            "N unpaid" only while zelle_allowed),
    │                            Juniors, then Today, Upcoming, Past; toolbar → Players
    ├── AdminJuniorsView.swift   Manage > Juniors: sessions by program (a draft marked, canceled and finished
    │                            ones left out), then one session: each class ahead against the cap, the
    │                            children with the parent's phone, and drop-ins with Approve and Decline;
    │                            prices, charges, refunds and setup stay on her laptop
    ├── AdminClinicDetailView.swift roster: courts, Came/No-show, Late cancel (inside the cutoff), invite,
    │                            cancel invite, Remove on a Pool row, late requests, Message Players (with her
    │                            saved messages); the player's note under the name (decision 0039); once the
    │                            clinic is over, Charge $N on each row admin_fees_due lists (admin_charge_player,
    │                            then stripe-charge; Processing, Charged, Declined beside it, No card), and
    │                            Remove for a player never to be charged (decision 0037; no Charge clinic since
    │                            2026-10-02, the More menu holds only Cancel clinic); late cancels on the Canceled
    │                            list with the red "Late cancellation" flag and their note, and Waive / Undo while
    │                            no charge is taken (decision 0040); Paid and Remind unpaid only while
    │                            zelle_allowed. From 1.0.3: guests in
    │                            You're In! with a Guest tag and a Court menu, More > Add guest (the full
    │                            question first), Change price and Charge half (rain) with the price line
    │                            under the date (0052, 0053), Set price on a row (0054), and on a 105 a
    │                            Rounds button and the rounds as text (0054)
    ├── MessageClinicSheet.swift Message Players from the clinic page, with her saved messages and, to a
    │                            group, photos (PhotosPicker, no permission; PhotoDraft)
    ├── ClinicBoard.swift        one message of a clinic's board with its photos (the player's page and the
    │                            pros'), one photo full screen with pinch zoom, and ProBoardSheet
    ├── SignUpClosesSheet.swift  when sign-up closes for one clinic, in New York time (admin_upsert_clinic
    │                            with the id and the close alone)
    ├── RoundsSheet.swift        the 105 rounds (decision 0054): Round 1 to 3, courts 1 to 5, six pickers
    │                            from You're In! and guests for Tara, and for a pro in the week, whose
    │                            list the sheet reads itself (clinic_round_people, 0056; read-only if it fails);
    │                            RoundsSummary, the text under the button
    ├── PlayersDirectoryView.swift Message everyone (20261130000006), search, member / active
    │                            switches, private note, Message (one
    │                            player, wherever they are; 20261107000002); the account's phone under
    │                            the name with Text and Call (1.0.3; a junior's reads "Parent's phone")
    ├── MessagePlayerSheet.swift Tara writes to one player from the Players tab (admin_message_player,
    │                            no clinic: a notification only); MessageEveryoneSheet, everyone,
    │                            members or non-members (admin_message_everyone, 20261130000006)
    ├── InvitePlayerSheet.swift  More > Invite a player: search anyone, invite (admin_invite_player),
    │                            "Already on this clinic" marked, the clinic-full question first; the
    │                            same sheet is More > Add a Player, straight in (place_player)
    ├── ProWalkInSheet.swift     a pro's Add Walk-In on today's juniors class (spec 05, 20261210000005):
                                 a child in the app by name (pro_walkin_children), or one typed with the
                                 parent and a phone (pro_add_walkin); no price anywhere
    └── ProTodayView.swift       a pro's Manage tab (decision 0025; named Today until 2026-11-07): the
                                 week's clinics by day (pro_week), who is You're In!, a court menu on
                                 every row (pro_assign_court), Messages (the board, with photos), each juniors class with its children,
                                 ages, Session or Drop-In and parents' phones (pro_junior_week,
                                 decision 0068), Came / No-show and Late cancel on
                                 today's only (Tara's alert without "The fee applies."), and a
                                 Rounds on a 105, which the pro sets (admin_set_round_court and
                                 clinic_round_people, decision 0056; read-only under 0054); nothing else
```

Four ideas run through the client code:

1. **One Supabase client.** The publishable key ships in the binary on purpose:
   it grants only what the grants and RLS allow. Every real permission lives in
   Postgres.
2. **Repositories are the only door to the network.** Views never touch
   `supabase` directly. One place to change when an RPC changes, and one place
   a reviewer can confirm the client never reads a hidden table.
3. **Models mirror the views, and absence is a feature.** `CoreModels.swift`
   has no field for capacity, counts, or other players, because those columns
   are not in the views the client reads. The app cannot display a hidden fact
   even by accident. (`AdminRepository`'s models are the exception, and they
   are fed by admin-only views and RPCs that return zero rows to a player.)
4. **`SessionStore` is the injected identity.** `RootView` switches on
   `session.phase` (`loading` / `signedOut` / `needsProfile` / `signedIn`).
   `needsProfile` exists because Supabase sign-up creates only an auth user;
   `create_my_account` creates the `accounts` and `players` rows with the
   caller's `auth.uid()` as the id and `role` hard-coded to `member`.

Copy rule (hard rule 13): every user-visible string is either Tara's verbatim
or plain chrome checked by Alex. `scripts/extract-copy.py` snapshots every
string the extractor can see (direct `Text` / `Button` / `Label` literals,
HTML text nodes, and since 2026-12-21 any sentence that is returned,
assigned, passed or in a ternary, JS template literals included) into
`docs/copy-approved.txt`; CI fails on one of those that is not in the
snapshot; `docs/copy-review.md` is where new ones wait;
`tests/extract-copy-selftest.sh` (in the same CI job) pins what the
extractor must and must not read. Labels with no end mark in a `return`,
sentences joined with `+`, and short HTML labels are still invisible to it,
a known gap (`docs/backlog.md`, 2026-09-12), not a guarantee.

---

## 5. The backend (Supabase / Postgres) and its security model

### Hosted project

- **Project ref** `amnaxvznkadkgzdxzegw` (`fxe-tennis`, `us-east-1`),
  Postgres 17, on the Pro plan since 2026-11-13 (checklist D3), so it no
  longer pauses after a quiet week. The nightly backup job still runs its
  keep-warm query from the free-tier days.
- **Local development** uses the Supabase CLI pinned to **2.115.0** (also in
  CI; a version drift hid a broken grant surface for days). `supabase db reset`
  applies every migration then `supabase/seed.sql`.
- **Migrations** in `supabase/migrations/` apply in filename order and are
  pushed to hosted only with `supabase db push`. An applied migration is
  never edited, only superseded; CI enforces it.

### The central security rule, in plain terms

Nine things are hidden from players:

> clinic capacity, number registered, spots remaining, Waitlist size, other
> players' names, court assignments, other players' payment status, private
> coaching notes, and clinic location.

None of that can be enforced in a client: anyone with a proxy reads the raw
JSON. The hiding is done in the database by three mechanisms:

1. **Grants are explicit, in both directions.** Supabase's bootstrap gives new
   tables and views full privileges for `anon` and `authenticated`, and
   Postgres gives PUBLIC `EXECUTE` on every new function. Every migration
   therefore revokes before it grants (hard rule 11), and `authenticated` is
   granted exactly (`information_schema.table_privileges` and
   `column_privileges`, 2026-09-12; re-derived on hosted 2026-11-14): `SELECT`
   on `accounts`, `players`, `late_requests` and `app_settings`, and by column
   on `notifications`, `payments` and `level_approvals` (RLS scopes all but
   `app_settings` to the caller; settings are player-safe by rule; on
   `notifications` the SELECT is a column list since 20260923000001, so the
   push audit columns `delivered_at` and `delivery_error` are withheld), column
   `UPDATE` on `accounts(first_name, last_name, phone)`,
   `players(first_name, last_name, adult_rating, date_of_birth, level_note)`
   (a player sets their own rating since 20261204000001, Tara's ask of 2026-12-03) and
   `notifications(read_at)`, `SELECT` on the narrow views, and `EXECUTE` on the
   client RPCs. That is what the migrations write; hosted also holds writes
   and `MAINTAIN` on `news_reads` and `MAINTAIN` on `accounts` and `players`
   that no migration wrote (found 2026-11-14), revoked by a migration in its
   own PR. `anon` holds nothing: no table, no view, no function. `tests/sql/grants_are_explicit.sql`
   enumerates `pg_class` and `pg_proc` rather than naming objects, so an
   object added next month is covered before anyone remembers to list it.
2. **Narrow views** expose exactly the safe columns:

   | View | What it is | Who sees what |
   |---|---|---|
   | `clinics_public` | Published clinics that have not ended, and a canceled one only to an account with a player who was on it (20261120000002); a private one only to an account with a player on it in You're In!, Waitlist or Response Needed (20261130000003, decision 0062); both price rates, no capacity or counts | any authenticated user |
   | `my_registrations` | The caller's own registrations (no court, no `canceled_by`), with her own note for Tara (`player_note`, decision 0039) | scoped by `owns_player()` ; and, on a Waitlist row, her own place in it (`waitlist_position`, decision 0064, 20261204000002) |
   | `my_clinic_messages` | `everyone` messages for your clinics plus targeted messages sent to you, with their `photo_paths` (20261202000001) | scoped to the caller |
   | `my_news` | Published news for your audience with a per-account read flag | scoped to the caller |
   | `clinics_admin`, `registrations_admin`, `templates_admin` | Explicit column lists (never `select *`, which freezes at creation) `where is_admin()`. `registrations_admin` adds the computed `has_card` and `charge_status` so the roster can offer Charge, and carries `player_note` (decision 0039), `fee_waived_at` (decision 0040), `price_cents_charged` and `price_set_by_admin` (decision 0054) | admin only, else zero rows |
   | `revenue_by_clinic`, `revenue_by_segment` | Reconciliation aggregates | admin only |
   | `payments_ledger` | Card payments with player and clinic named (2026-09-12): `id, kind, amount_cents, currency, status, failure_reason, created_at, updated_at, registration_id, refunds_payment_id, account_id, first_name, last_name, clinic_id, clinic_name, clinic_starts_at, failure_code, livemode, dispute_status, resolved_at` (`failure_code` appended 2026-09-26, 20260926000010; `livemode` 2026-09-27, 20260927200001, which also hides test-mode rows once `app_settings.stripe_live_since` exists; `dispute_status` 2026-09-28, 20260928200001; `resolved_at` 2026-09-28, 20260928700001). Exists because `registrations` is unreadable to clients on purpose, so PostgREST cannot embed through it | admin only |

   Views run with owner rights (not `security_invoker`), which is why writes
   through them are revoked outright: an auto-updatable view would bypass RLS.
3. **`service_role` is the one trusted writer.** Edge functions use it to write what no client may (ledger status, card summaries). It bypasses RLS by design and holds DML on every table by explicit grant (20260912000002) after the PUBLIC revokes had silently taken that away; the grants probe pins it.
4. **RLS on the base tables** as defense in depth. The grants are the
   load-bearing control; the policies catch what a grant mistake would miss.

### Who is an admin, who owns a player

- **`is_admin()`**: the caller's `auth.uid()` maps to an `accounts` row with
  `role = 'admin'`. The admin views are `… where is_admin()`, so that
  predicate is their entire access control.
- **`owns_player(player)`**: the player belongs to the caller's account. This
  scopes `my_registrations` and every player-facing RPC.
- **`require_admin()`** raises `42501` unless `is_admin()`; every admin RPC
  opens with it.
- **`is_pro()` / `require_pro()`** (decision 0025, 20260928600001): the
  caller's live account has `role = 'pro'`; a deleted account is never a pro.
  Asked only by the pro RPCs below (`pro_today`, `pro_week`, `pro_assign_court`,
  `pro_set_no_show`, `pro_mark_late_cancel`) and `clinic_rounds`; no policy, view or grant mentions a
  pro, so a pro reads from every table and view exactly what a member reads
  (`tests/sql/pro_role.sql` counts it relation by relation).
- **Becoming a pro.** Only `admin_set_pro(account, bool)`, only Tara's, and
  only between member and pro: never an admin's account, a deleted one or her
  own. The web admin's Players tab has the box; a pro cannot sign in there.
  The app never shows a pro the waiver or the card step
  (`SessionStore.skipsPlayerSteps`, decision 0040); the server does not
  exempt a pro, so a pro who registers is asked for both like any player.
- **Becoming admin.** `role` is never a parameter anywhere, and no sign-up
  arrives as an admin (20261231000001; until then Tara's email did, which is how
  she got in). It takes a hand on the database: John by migration
  (20261211000006), a new club's coach by the step in `clubs/README.md`.

### The privilege-column protection

A player could once `update accounts set role = 'admin'`. Migration
`20260802000003` closed it three ways, any one sufficient: column-level
grants (`authenticated` may update `accounts`: name and phone; `players`: name,
rating, date of birth, level note; never `is_member`, `role` or `account_id`), `WITH CHECK` pinning
identity columns, and triggers (`guard_account_privilege_columns`,
`guard_player_owner_column`). `tests/sql/privilege_escalation.sql` performs
the attack and asserts it fails. Since 20260928600001 the account trigger
also refuses any role change except member <-> pro, whoever makes it, so no
future code path can demote Tara or promote anyone to admin
(`tests/sql/pro_role.sql`, r5).

### The tables

| Table | What it holds |
|---|---|
| `accounts` | Login identity. `role` is `member`, `pro` (decision 0025) or `admin`. One row per `auth.users` row, created by `create_my_account`. Also `stripe_customer_id` and the card *summary* (`card_brand`, `card_last4`, `card_added_at`, and since 20261014000003 `card_payment_method_id`, which `payment_method.detached` matches), written only by the webhook, so a player cannot forge one. Since 20260928700001 `card_declined_at` and `card_decline_code`: set when a charge on the account goes from pending or processing to `failed` with a Stripe code (trigger `payments_card_decline`), at the time that charge was **attempted**, and only if it was attempted after the card on file was saved and no charge attempted after it has gone through; cleared by a success attempted no earlier than it, by a card saved by the Stripe pipeline (trigger `accounts_card_decline`, which also refuses any change to the two made for a signed-in person and clears nothing when such a path writes a card date), and by `stripe_cutover_to_live`; a card removed leaves it. The code is Stripe's except `lost_card`, `stolen_card`, `fraudulent`, `merchant_blacklist` and `pickup_card`, kept as `generic_decline`. No client may write them, the owner reads them to be told why, and while they are set `register_for_clinic` and an Accept refuse `card_declined`. |
| `players` | One row per person who can be registered. `adult_rating`, `is_member` (self-reported, corrected by Tara), `is_active` (archive, never delete). |
| `player_notes` | Tara's private note per player. Reached only through `admin_player_note` / `admin_set_player_note`. |
| `clinic_templates` | Reusable definitions; prices derive from duration via `default_price_cents`. |
| `clinics` | A scheduled clinic: capacity, both prices, `member_opens_at` / `public_opens_at` / `closes_at` (defaults from triggers: windows from the service week, close 3 h before start), `status`. `junior_program_id` (20261203000002, decision 0063): a juniors clinic for one program, how Elite runs by the day; only a juniors clinic carries one, and a program that needs approval admits only approved children (`guard_junior_program_approval` on registrations and late requests). |
| `registrations` | Clinic × player with `status`, `paid`, `court_number` (1-5), `source`, the price snapshot (`price_cents_charged`, `was_member`, `duration_minutes`), and since 20260912000005 `late_cancel` + `cancel_note` (decision 0010). |
| `late_requests` | "Can I still get in?" after the close; Tara approves or declines. |
| `level_approvals` | Decision 0048: a player's request for, or Tara's approval of, clinics above their rating, one row per level. Read by its player and Tara; written only by `request_level_approval` and `admin_set_level_approval`. |
| `junior_programs` + `program_approvals` | Decision 0061 (20261118000001), juniors phase 1. Tara's programs (Red Dot, Orange Dot, Recreational Yellow, Junior Elite, Elite: her name, description, age guidance, `needs_approval`, order, archived with `active`), and a child's request for, or Tara's decision on, a program that needs approval (one row per child and program, no season, so it covers school year and summer). No client grant on either: reached only through the functions below. |
| `clinic_guests` | Decision 0052: Tara's guests, a first and last name on one clinic for someone not in the app. Closed to clients; read and written only by the `admin_*` guest RPCs. Removed is `removed_at`, never a delete. |
| `clinic_round_spots` | Decision 0054: Tara's 105 rounds. Round 1 to 3, court 1 to 5, side 1 or 2, spot 1 to 3, each a You're In! registration or a live guest of the clinic; one place per person per round. Closed to clients: written only by `admin_set_round_court` (Tara, and since decision 0056 a pro for a clinic in their week), read only by `clinic_rounds` (Tara, and a pro for a clinic in their week). A layout she rewrites, so a court is replaced whole. `registrations` gained `invited_when_full` (stamped by a trigger whenever a row enters Response Needed) and `price_set_by_admin` (decision 0054) |
| `clinic_messages` + `clinic_message_recipients` | Broadcasts; targeted audiences are snapshotted at send time. `clinic_messages.photo_paths` (20261202000001) names the message's photos in the `clinic-photos` bucket, any number, each on one message only. |
| Storage bucket `clinic-photos` | 20261202000001: Tara's photos for a clinic's message board. Private, 1 MB per file, `image/jpeg` only; objects are `<clinic_id>/<uuid>.jpg`. No client inserts (no insert policy, Tara included): a photo enters only through the `clinic-photo-upload` edge function, which removes its GPS. Two policies on `storage.objects`, both `to authenticated`: Tara deletes (`is_admin()`), and `can_read_clinic_photo(name)` (owner rights, revoked from PUBLIC and anon) reads: Tara under any storage operation; an account that sees a message carrying the photo on `my_clinic_messages`, or a pro for a message on `pro_clinic_messages`, only by downloading it (operation `object.get_authenticated`), never by signing a URL, listing or reading its info. Nobody updates an object or a bucket row. A photo uploaded and not yet sent is Tara's alone. Photos go 90 days after their clinic ends (`expired_clinic_photos()`, service_role only, removed by `clinic-photo-purge` from the nightly retention job, whose credential is `PHOTO_PURGE_TOKEN`, not the service role key); the message and its `photo_paths` stay. A pro never reads a juniors clinic's board or photos (decision 0061). |
| `news_posts` + `news_reads` | Announcements; read state per account. |
| `notifications` | In-app rows written by RPCs (players and Tara). Readable by the owner, eight named columns; only `read_at` is writable. `delivered_at` / `delivery_error` are written by the `push` edge function and readable by no client (20260923000001). Every insert fires `push_on_notification`, which posts the row id to `push` through pg_net once the vault secrets `push_function_url` and `push_webhook_secret` exist, and does nothing until then. |
| `devices` | APNs tokens, one row per phone, written only by `register_device` / `unregister_device`; the `push` edge function reads them. A token belongs to one account, the one that registered it last: unique on `apns_token` (`devices_apns_token_key`, 20261221000001), so a phone someone left without signing out stops getting their pushes when the next person signs in on it. |
| `my_past_clinics` (view) | A player's own finished clinics with only their own outcome: name, time, status, no-show, late, price snapshot, paid. Own rows only, none of the nine hidden facts (feature review 09-02; decision 0012 §10). |
| `card_consents` | One row per card permission (decision 0015 §7): the server's copy of the words, their version, the time, the app build. Written only by `record_card_consent`; read by `my_card_consent` and by `stripe-setup-intent`, which refuses a card setup without one; kept while the account exists and 90 days after `deleted_at`, then removed by `purge_expired_card_consents()` from the nightly `retention` job. No client privilege |
| `waivers` + `waiver_acceptances` | Tara's Adult Tennis Participation Waiver, one row per version, and each electronic signature (typed legal name, account email, time, app build). Reached only through `current_waiver`, `my_waiver_accepted`, `accept_waiver` (decision 0013). A signature RESTRICTs a hard delete of its account (20260927200002), as a card consent does: nothing deletes a signature. |
| `junior_waiver_acceptances` | Decision 0061 (20261118000001): a parent's electronic signature of the junior (parent/guardian) waiver for one child, per version: child, signer account, typed legal name, account email, time, app build. `waivers.kind` is `adult` or `junior`, and each acceptance table carries its kind in a composite foreign key, so an adult signature cannot be on junior text or the reverse. The current junior text is the one `app_settings.junior_waiver_version` names; none exists until her text is published, and until then every child reads `not_available`. Written only by `accept_child_waiver`, which keeps the child's name and birthday as signed (20261118000002); the trigger `guard_junior_waiver_acceptance` refuses a row whose child is not an active junior of the signer, and any edit (`signature_is_final`). RESTRICT on the child and the signer. |
| `junior_sessions` | Decision 0063 (20261203000002), juniors phase 2: a school-year session is one program on one weekday (`weekday` derived from `first_date`) over a date range, with a time (New York), Tara's cap, member and non-member prices for the whole session and for a drop-in, separate member and non-member opening times, `signup_open` (false: drop-in only), `dropins_by_week` (true: a drop-in date opens with its week, decision 0071, 20261226000001) and `draft` / `published` / `canceled`. Monday and Wednesday are two sessions. Tara's alone; parents read it through `junior_sessions_for_child`, with no cap or count. |
| `junior_session_skips` | Decision 0063: Tara's days off in a session; a class date is a date in the range, on the weekday, not a day off (`junior_session_dates`). Taken back by `removed_at`, never deleted. |
| `junior_session_signups` | Decision 0063: a child in a whole session (`in` / `canceled`), the account that booked and pays, the price and membership snapshot at sign-up (`price_set_by_admin` when Tara set it), `paid_at` from the ledger. One live sign-up per child and session (`junior_session_signups_one_live`). |
| `junior_session_absences` | Decision 0063: Can't Attend, one row per sign-up and class date; informational, no refund. |
| `junior_session_no_shows` | Decision 0068: a session child's Came / No-show on one class date as a pro set it (`no_show`; no row means Came), the last pro to set it and when; set back to Came, the row stays. No client grant; written only by `pro_set_junior_no_show`, read by `pro_junior_week`. |
| `junior_walkins` | Spec 05 and question 194 (20261210000005): a child who came to a juniors class without booking, added by a pro or Tara. `player_id` once the child is known, `dropin_id` the approved drop-in that carries the attendance and the fee (none when the child is signed up for the session), the names, parent and phone the pro typed, a note, who added, linked and removed it; removed, never deleted. One live walk-in per name per class. No client grant; written by `pro_add_walkin`, `admin_link_walkin` and `admin_remove_walkin`, read by `admin_junior_walkins` and `pro_junior_week`. |
| `junior_dropins` | Decision 0063: one requested class date (`requested` / `approved` / `declined` / `canceled`), the price shown when the parent asked, `no_show`, `paid_at`. One live request per child, session and date (`junior_dropins_one_live`). Pending requests hold no place. |
| `payments` | The money ledger (decision 0009): one row per clinic fee, late cancel, no show or refund (`replaced_at`, 20261223000001: this fee was refunded and Tara then set another price; no client reads it), with Stripe ids and a status only the edge functions or admin RPCs change. On a decline, `failure_reason` is Stripe's sentence and `failure_code` its machine code (`decline_code`, else `code`: `insufficient_funds`, `expired_card`, ..., 20260926000010), both written only by the Stripe edge functions. `livemode` is Stripe's own flag for the row's PaymentIntent or Refund (20260927200001): false (test mode) is never money, so the board report skips it and it never moves the Paid flag; since 20260927300001 it also stops counting as a charge anywhere once the club has switched to live (`payment_is_real`), and the one-charge unique indexes skip it. `first_attempted_at` (20260927300003) is stamped by `stripe-charge` at a row's first claim and measures the retry window; no client role can read or write it, so players read their own rows through a column-level SELECT of every other column. Chargebacks (20260928200001): `stripe_dispute_id`, `dispute_status` (Stripe's word), `dispute_reason`, `dispute_amount_cents` (what the bank disputes), `dispute_withdrawn_cents` (what Stripe actually took from the balance for it, from the dispute's balance transactions: nothing for an inquiry, a won dispute, or a charge already refunded), `disputed_at`, `dispute_due_by` (Stripe's respond-by) and `dispute_event_at` (the event that last wrote them), written only by `stripe-webhook` through `stripe_record_dispute`; not in the column list, so no client reads them, not even the payer (who can see `updated_at` move); a check constraint refuses a status without its id, amounts and event time. One dispute per payment. `resolved_at` and `resolved_by` (20260928700001): Tara's Resolved on a declined charge, written only by `admin_resolve_decline`, not in the column list; an update that writes only these (or nothing at all) keeps `updated_at`, which is when the charge failed. Since 20261203000002 (decision 0063) a row has exactly one parent: `registration_id` (now nullable), `junior_signup_id` (kind `session_fee`) or `junior_dropin_id` (kind `dropin_fee`), with one live fee each (`payments_one_live_session_fee`, `payments_one_live_dropin_fee`); a refund takes its charge's parent by trigger, and a live success or full refund sets the junior row's `paid_at`. Junior fees are not in `payments_ledger`, `money_rows` or the board report, which read through `registrations`. |
| `message_templates` | Tara's saved messages (decision 0030): her own text, trimmed at its two ends, 1 to 1000 characters, `archived_at` for Remove. One live copy of any text, by a unique index on `md5(body)` over live rows. RLS on, no policy, no client privilege; reached only through the three `admin_*message_template*` RPCs. Nothing seeds it and nothing writes to it but her. |
| `admin_settings` | Admin-only key/value (20260929000004): no client grant at all, unlike `app_settings`, which every member may read. Holds `board_share_percent`, Foxcroft's share on the board report (10 until Tara sets it; question 101) |
| `app_link_visits` | Opens of the app link per New York day and source, `qr` or `link`, a count only (decision 0031, 20260929000005). No client grant; written by the `app-visit` edge function through `record_app_link_visit` (service_role only), read by Tara through `admin_app_link_visits` |
| `app_diagnostics` | Crash, hang, CPU, disk-write and launch reports from MetricKit (decision 0035, 20261014000001), and answers the app could not read (`unreadable`, 20261230000001): `kind`, the app version, build, iOS version and model, and MetricKit's JSON (`payload`, at most 64 KB of its text form, by a check). `account_id` is who sent it, kept only for the rate limit: `purge_app_diagnostics()` (the nightly `retention` job in `backup.yml`, 20261014000002) nulls it on rows older than 24 hours and deletes rows older than 90 days, the trigger `app_diagnostics_forget_deleted_account` nulls it the moment `accounts.deleted_at` is set (so `delete_my_account` unlinks at once), and the foreign key is `on delete set null`. RLS on, no client privilege at all, column-level included; written only through `report_app_diagnostic` (the account is `auth.uid()`, 20 per account per rolling 24 hours), read only through `admin_app_diagnostics`, which returns no account |
| `app_versions` | One row per account: the app version and build it last reported, and when (`seen_at`), 20261130000005. For Tara's count of who is still on an old version before `min_app_version` is raised. Each part checked by the table (1 to 4 dot-separated numbers, no leading zero, at most 20 characters). RLS on, no client privilege at all; written only through `report_app_version` (the account is `auth.uid()`), read only as counts through `admin_app_versions`. The trigger `app_versions_forget_deleted_account` removes the row the moment `accounts.deleted_at` is set; the foreign key cascades on a hard delete |
| `app_settings` | Player-safe strings and switches, set by migration except the keys two admin functions write (`admin_set_tara_text_phone`, `admin_set_court_settings`), e.g. Tara's payment line, and the payment policy keys (`payments_enabled`, `cancel_cutoff_hours`, …). `stripe_live_since` appears only when `stripe_cutover_to_live()` has run. Never anything hidden. | `min_app_version` (20261130000005) is the required-update gate's minimum: 1.0.0, which blocks nobody, raised only for a release players must have. Never anything hidden.
| `calendar_feeds` | One calendar-feed token per account (decision 0029, 20260929000003): 32 random bytes as hex, the only credential for `GET /functions/v1/calendar-feed?t=<token>` (calendar apps send nothing else). No client privilege and RLS with no policy; made by `my_calendar_feed_token`, replaced by `reset_my_calendar_feed`, read by `calendar_feed_events`; removed by the trigger `calendar_feed_forget_deleted_account` when `accounts.deleted_at` is set, and cascaded by a hard delete. A token is a credential, not history |
| `review_links` | One row per link to Tara's review page (`web/review.html?t=<token>`, 20260921000010). The token is the credential: 24 random bytes, URL-safe, minted by `admin_create_review_link`; `revoked_at` retires a link without deleting what it collected. No client role holds anything on it. |
| `reset_links_issued` | One row per password-reset link Tara makes for a member (decision 0017): whose account, who made it, when. Written by the `admin-reset-link` edge function as `service_role` before the link exists; no client privilege. Audit only: a reset link signs whoever opens it in as the member |
| `review_responses` | Her answers, one jsonb blob per (link, page version), replaced on every save; `updated_at` stamped by trigger with `clock_timestamp()`. Written only by the `review-submit` edge function as `service_role`, read back by `admin_review_responses`. |
| `courts`, `court_hours` | Decision 0058 (20261211000005): courts 1 to 5 (the numbers `registrations.court_number` uses) and the bookable hours per New York weekday, 7:00 AM to 9:00 PM until Tara sets her own (questions 197 to 207). No client grant; read through `court_day` and `admin_court_day`. |
| `court_testers` | Decision 0058 (20261211000005): who may use the member side of court booking while `courts_live` is off (John, 2026-11-16: TestFlight testers only until he is sure). Tara's choice, never in code; a removed tester keeps the row with `removed_at`, and deleting an account takes it off. No client grant; through `admin_set_court_tester`, `admin_court_testers` and `courts_available_for_me`. |
| `court_bookings` | A member's (or Tara's, `made_by_admin`) booking of one court: account, start and end, `booked` or `canceled` with who and when, an optional "Playing with". **No double booking:** an exclusion constraint on (court, time range) while booked. No client grant; deleting an account cancels its upcoming bookings by trigger. |
| `court_blocks` | Tara's holds on one court or every court (null), with a reason; removed, never deleted (`removed_at`). No client grant. |

Enums: `account_type`, `account_role` (`member` / `admin` / `pro`), `player_kind`, `clinic_audience`
(`juniors` is offered on Tara's laptop since 2026-12-09, for Elite days), `clinic_status`, `registration_status`
(`in` / `pool` / `response_needed` / `canceled`), `message_audience`
(`everyone` / `in` / `pool` / `response_needed` / `unpaid` / `player`),
`news_audience`, `news_status`, `registration_source`, since decision 0009
`payment_kind` (`clinic_fee` / `late_cancel` / `no_show` / `refund`, and
since decision 0063 `session_fee` / `dropin_fee`) and
`payment_status` (`pending` / `processing` / `succeeded` / `failed` /
`canceled`), and `player_gender` (`female` / `male`, decision 0044).

### The RPCs

**Player-facing** (self-gated by `owns_player()` or `auth.uid()`):
`create_my_account`, `register_for_clinic` (takes the player's private note for Tara as an optional third argument, decision 0039, read only through `registrations_admin` and `my_registrations`; `set_my_registration_note` changes or clears it on her own live spot until the clinic starts; refuses `card_required` once payments are on unless a card is saved, meaning `card_last4` and not merely a Stripe customer; `waiver_required` until the current waiver is signed; `back_to_back_105` for a non-member taking a second 105 the same New York day earlier than 48 hours before the earlier start, decision 0015, using `is_105` and `back_to_back_105_opens_at`; `card_declined`, with Stripe's code in the hint, while the account's card is declined, checked after `card_required` and under the same two switches, 20260928700001; since 20260928000001 it tells the player in Tara's words, #1 You're In with the New York day and time or #5 Added to the Waitlist), `record_card_consent` / `my_card_consent` / `card_consent_text` (the permission box, decision 0015 §7), `respond_to_invitation` (an Accept is refused `card_declined` while the card is declined, 20260928700001, and `card_required` while payments are on, cards are required and none is saved, 20261012000001, decision 0040; nothing moves on either refusal, and Decline still works; an accept sends the player her #3, never #1 as well, and not at all once Tara has canceled the clinic; the admins read "{player} accepted their spot in {clinic}." or "{player} declined {clinic} and is back on the Waitlist.", or "{player} declined {clinic}." when the decline cancels the spot (0051, 0054), 20260928000001),
`cancel_registration(p_registration, p_note)` (inside the 3-hour cutoff the cancel is late and the fee applies; the note is optional, decisions 0012/0013; the admins are told only when the caller owns the player, "{player} canceled {clinic}." plus the late and note suffixes, so Tara's own removal no longer reads in her Action Needed as the player canceling, 20260927100002; since 20260928000001 Tara removing someone from the Waitlist of a published clinic sends them her #6, and her removal from You're In! still tells nobody), `leave_pool` (archives the row as canceled since 2026-09-21), `request_late_spot`,
`mark_news_read`, `register_device` / `unregister_device` (the account is
always `auth.uid()`; `devices` stays client-unreadable; registering a token another account held moves it to the caller, 20261221000001), `current_waiver` / `waiver_version` / `my_waiver_accepted` / `accept_waiver` (the waiver, decision 0013 §4), `my_calendar_feed_token` / `reset_my_calendar_feed` (the account's calendar-feed token, made on first use, the same until a reset; the account is `auth.uid()`, never a parameter; `account_not_found` once deleted; decision 0029), `delete_my_account` (scrubs the person, keeps history; the `delete-account` edge function then removes the sign-in through Supabase's admin API, decision 0013 §5), `zelle_allowed` (false: the card is the only way to pay).

**Pro** (each asks `is_pro()`, decision 0025, 20260928600001; the week,
20261107000002): `pro_clinic_messages(clinic)` (20261202000001, the pros'
message board: every audience but Unpaid and one player, sent since the
clinic was published, never a juniors clinic (decision 0061), newest first,
as id, body, sent_at and photo_paths; one rule with the photo check,
`pro_board_messages()`, internal), `pro_add_walkin` and `pro_walkin_children` (20261210000005: a walk-in on today's class, a known child an approved drop-in at the session's drop-in price through the internal `junior_walkin_dropin`, a new one waiting for Tara; the children a pro may pick by name, with age and parent only), `admin_junior_walkins`, `admin_link_walkin` and `admin_remove_walkin` (her Action Needed card, "Payment follow-up needed": linked once, reusing a drop-in the child already has, never a second), `pro_junior_week` and `pro_set_junior_no_show` (decision 0068:
the juniors classes of the week with each child's age, kind, absence and parent's phone, and
Came / No-show on today's started class; no money), `pro_week` (pro_today's columns, then `kind`, adult or junior, 20261223000009, for today and the
six New York days after it) and `pro_assign_court` (court 1 and up or none,
on a You're In! row of one of those clinics; returns nothing; every refusal
reads `not_this_week`, so a pro learns nothing about other rows), `pro_today`
(today's clinics by the New York date, published and not canceled, and per
You're In! row only the registration id, first and last name, court,
`no_show` and `late_cancel`; a clinic nobody is in yet comes as one row with
no registration), `pro_set_no_show` and `pro_mark_late_cancel` (Tara's two
transitions, the same guards, only on today's clinics through the internal
`require_pro_today`, which checks the New York date first and locks the
clinic `FOR SHARE`; they return nothing, because Tara's versions return the
whole row with its price and Paid flag). **A pro is never told who was
charged:** once any row of a clinic holds a live fee (the internal
`pro_clinic_locked`), every mark on that clinic answers `clinic_locked`,
charged rows and uncharged alike, and a charge that commits while a mark waits
for its row is caught by a second look after the row lock (the sql-auditor's
finding, 2026-09-28: a per-row refusal had told a pro who was charged and whose
card was declined). `new_york_date` is the date helper both use. The 105
rounds in the week (decision 0056, 20261111000002): `admin_set_round_court`
lets a pro through for a published clinic from today to six days out
(`not_this_week` otherwise, one answer for everything outside), and
`clinic_round_people` is who a round is picked from (You're In! and live
guests: the id, first and last name, guest or not, by last name), read by Tara
and by a pro in the week; `clinic_rounds` is the read (decision 0054).

**Admin** (each opens with `require_admin()`):

| RPC | What it does |
|---|---|
| `admin_upsert_clinic`, `admin_upsert_template`, `admin_set_template_archived`, `create_clinic_from_template` | Build the week. Templates are copy-on-create; archived, never deleted (`admin_delete_template` remains but the web admin no longer offers it). |
| `publish_clinic`, `cancel_clinic` | Draft to published; cancel and notify everyone live. |
| `invite_from_pool`, `cancel_invitation` | Tara's hand-pick from the Waitlist: before the clinic's New York day and outside the cutoff it puts the player straight into You're In! with #1 (Move In, decision 0047); on clinic day it is an invitation; and taking it back. |
| `admin_set_pro` | Tara's switch, member <-> pro (decision 0025): a conditional update that touches only a live member or pro account; refuses an admin (`cannot_change_an_admin`), a deleted account (`account_deleted`), her own (`cannot_change_own_role`) and an unknown one (`account_not_found`); setting the state an account already has returns it again. Returns the role afterwards. |
| `admin_mark_late_cancel` | Tara records a late cancellation for someone who told her (a text an hour before; 20260927100002): You're In! to Canceled, `late_cancel` set, `canceled_by` her, optional note; after the clinic her Charge on that row charges it as a late cancel, or she waives it. Only inside the cutoff or later (`not_late_yet`), never once the row is charged (`charged_refund_first`) or on a canceled clinic; tells nobody. Her plain Remove (`cancel_registration`) stays free. |
| `resolve_late_request` | Put a late asker in, or say no room. A full clinic is refused once, `clinic_full` with the count (`8/8`) as the hint for Tara's question; `p_even_if_full` is her yes and puts them in past the cap (decision 0072, 20261228000001). App 1.1.2 never sends it, so it is still told the clinic is full. Not into a canceled or finished clinic, yes or no. |
| `place_player` | Walk-up placement; ignores window and capacity by design; still snapshots the price. Since 20260928000001 it sends the player Tara's #1 when this placement is what put them in: not when they were already in, not for a draft, canceled or already-started clinic, and not when it is `resolve_late_request` placing an approved late asker (that answer is its own row). It reads the clinic row `FOR UPDATE`, the lock `register_for_clinic` takes, and the player's live row `FOR UPDATE`, so "already in" is exact under a double tap or a simultaneous Accept. |
| `set_paid`, `assign_court` | The court sheet. `assign_court` is the one unconditional update in the schema: a court is a value, not a transition. |
| `admin_message_templates`, `admin_save_message_template`, `admin_archive_message_template` | Her saved messages (20260928900001, decision 0030): the live ones newest first; save (trimmed, 1 to 1000 characters, `message_empty` / `message_too_long`) returning the new row or the live one already holding the text; Remove stamps `archived_at` once and answers false if it was already removed. A pro is refused like a member. |
| `send_clinic_message` | Audiences `everyone` / `in` / `pool` / `response_needed` / `unpaid`, resolved server-side. The one-tap unpaid reminder is this with a fixed body. Refuses `player` (`invalid_audience`): that audience is `admin_message_player`'s. Since 20261202000001 takes `p_photo_paths text[] default null` (the three-argument call still resolves): each path an object in `clinic-photos` under `<clinic>/`, the id compared in lower case, locked `for key share` while the message is written (`photo_not_found`), once per message (`photo_duplicate`), on no other message (`photo_in_use`). |
| `admin_set_clinic_prices`, `admin_set_rain_half`, `reprice_clinic` | Decision 0053 (20261107000004). A clinic's two prices any time, and `clinics.rain_half` ("Charge half (rain)", shown in `clinics_admin`); either reprices, through the internal `reprice_clinic`, every registration on the clinic not marked Paid and holding no charge (`registration_has_live_fee`) to the clinic's price for its member status (`clinic_price_for`), halved to the cent while `rain_half` is on for someone You're In! who came; a no-show and a late cancel pay in full (question 103). The trigger `keep_rain_price` keeps each row right while `rain_half` is on. `invalid_price` outside 1 to 100000 cents. |
| `admin_set_clinic_private` | Decision 0062 (20261130000003). `clinics.is_private` on or off, Tara only, shown in `clinics_admin`; tells nobody. A private clinic is listed only to who is on it, and `register_for_clinic` and `request_late_spot` refuse anyone else with `clinic_not_found`, as an unpublished clinic; a player already on it hears `already_registered`, so a player's call never adds a row. `admin_copy_week` carries the flag |
| `admin_add_guest`, `admin_remove_guest`, `admin_set_guest_court`, `admin_clinic_guests`, `clinic_taken` | Decision 0052 (20261107000003). A guest is a first and last name on one clinic in `clinic_guests` (closed to clients; removed is `removed_at`), never a player or a registration, so nothing notifies, charges or shows one to a player. `clinic_taken` (internal) is You're In! plus live guests, the count `register_for_clinic`, `request_late_spot` and `resolve_late_request` compare with capacity. |
| `admin_set_registration_price`, `admin_set_round_court`, `clinic_rounds` | Decision 0054 (20261109000001). One registration's amount typed by Tara (null puts the clinic's back), kept through `reprice_clinic` and the rain trigger; never on Paid or a live fee. One court of one round of a 105, six ids (side 1 then 2, null for open), from You're In! and guests; someone on another court of the round moves. `clinic_rounds`: every spot with the name, guest or not, and `gone` once they left; Tara, or a pro for a clinic in their week (`not_this_week` otherwise). Since decision 0056 (20261111000002) `admin_set_round_court` also takes a pro for a clinic in their week, and `clinic_round_people` lists who can be picked. Also `respond_to_invitation`: a decline on the clinic's own day is canceled, and a player's Accept into a full clinic is `clinic_full` unless `invited_when_full` |
| `admin_message_player`, `admin_invite_player` | Tara's 11-06 list (20261107000002). `admin_message_player(player, body, clinic?)`: one player, wherever they are; with a clinic it is a `clinic_messages` row of audience `player` and one recipient (so only they read it there), without one a notification only (entity `player`); `message_empty`, `message_too_long` (over 2000), `player_not_found` for a deleted account. `admin_invite_player(clinic, player)`: anyone not already In, waiting or invited (`already_registered`, the status in the hint) on a published clinic that has not ended; always Response Needed with "A spot opened in ... Accept or decline.", whatever the capacity; source `invite`, so `respond_to_invitation`'s decline cancels it (Tara's notice: "... declined X.") instead of the Waitlist. |
| `search_players`, `admin_player_note`, `admin_player_note_edited`, `admin_set_player_note`, `admin_set_membership`, `set_player_active` | The directory. `search_players` returns `has_notes`, never the note; `admin_player_note_edited` returns the note's `updated_at` or null (20260912000004). `admin_set_membership` also moves the player's registrations in clinics not yet over, not Paid and not charged, to the new member status and its price (decision 0055, 20261111000001). |
| `set_my_gender`, `admin_set_player_gender`, `audience_open_to` | Decision 0044 (20261030000001). The player answers `players.gender` once (`gender_already_set` for a different second answer); Tara changes or clears it; `audience_open_to` is the rule `clinics_public` and the `audience_mismatch` trigger on `registrations` and `late_requests` share. `search_players` returns `gender`. |
| `request_level_approval`, `admin_set_level_approval`, `admin_level_approvals`, `admin_set_player_rating`, `clinic_level_from_name`, `level_approval_label` | Decision 0048 (20261105000002). `clinics.min_rating` is generated from the NTRP number in the name (`clinic_level_from_name`); a player rated below it registers or asks late only with an approval at that level or above (trigger `guard_clinic_level`, `level_approval_required`). The player asks once (Tara is notified); Tara approves (the player is notified), declines or removes, and lists every row with its label ("Ladies 3.0+", `level_approval_label`). A player changes their own rating in Edit details (20261204000001 dropped the trigger that kept it Tara's), and Tara changes it with `admin_set_player_rating`. INSERT on `players` is revoked from clients so a second player row cannot dodge the gate. |
| `my_children`, `add_my_child`, `update_my_child`, `remove_my_child`, `child_waiver_status`, `current_junior_waiver`, `junior_waiver_version`, `accept_child_waiver`, `list_junior_programs`, `admin_junior_programs`, `admin_save_junior_program`, `request_program_approval`, `my_program_approvals`, `admin_program_approvals`, `admin_decide_program_approval`, `admin_preapprove_program` | Decision 0061 (20261118000001), juniors phase 1, called only by the 1.0.5 app, the members' site and Tara's laptop (the apps already on phones read `players` and see the adult alone, phase 0). A parent adds, edits and archives their own children (a `players` row, kind junior, with a birthday; an adult account becomes `both`; the same name and birthday twice is `child_exists`; a child with an upcoming spot is not removed, `child_has_upcoming`); every other caller gets `not_your_child`. The parent signs the junior waiver per child and per version (`not_available` / `needed` / `signed`). Parents read active programs; Tara edits them. A parent asks approval for a program that needs it; Tara answers a request once (`approval_already_decided`) or preapproves; a declined child is not re-asked by the parent (`approval_declined`). `junior_waiver_signed` is internal, for phase 2. |
| `admin_update_child` | Tara corrects a child's name or birthday, also after the waiver is signed, when the parent is told only she can (`child_locked`, decision 0061 M3; 20261228000013). The signature keeps what was signed. A birthday in the future or more than 100 years back is `invalid_birthday` for her and for the parent (a year typed "17" on the website is the year 17). Edit on the child's row, Players tab on her laptop. |
| `junior_sessions_for_child`, `junior_sign_up`, `junior_cant_attend`, `junior_request_dropins`, `junior_cancel_dropin`, `my_junior_bookings`, `junior_clinics_for_child`, `admin_save_junior_session`, `admin_publish_junior_session`, `admin_cancel_junior_session`, `admin_add_session_skip`, `admin_remove_session_skip`, `admin_add_to_session`, `admin_cancel_signup`, `admin_cancel_dropin`, `admin_set_signup_price`, `admin_set_dropin_price`, `admin_decide_dropin`, `admin_set_dropin_no_show`, `admin_charge_junior_signup`, `admin_charge_junior_dropin`, `admin_junior_sessions`, `admin_junior_session_roster`, `admin_junior_dropins`, `admin_junior_session_days`, `admin_junior_fees_to_follow_up`, `admin_set_clinic_program`, `admin_junior_clinic_programs` | Decision 0063 (20261203000002, review 20261203000003), juniors phase 2, for the 1.0.5 app, the members' site and Tara's laptop. A parent, for their own active child with the current junior waiver signed and a saved card: lists published sessions with the child's prices and opening (never a cap or count), signs up (`session_full`, `registration_not_open`, `program_approval_required`, `dropin_only`), reports Can't Attend, asks for drop-in dates on any session (all or none, any time once published, no program approval; Tara's answer, 20261203000004) and cancels one free before class. On a session with `dropins_by_week` on (decision 0071, 20261226000001) a date opens at the member or public time of its own Sunday to Saturday week (internal `junior_dropin_opens_at`): before it the request is refused, `dropin_not_open_yet`, and `junior_sessions_for_child` leaves the date out of `class_dates` unless the child is signed up. Since decision 0070 (20261213000001) a date in a program that does not need approval (`junior_programs.needs_approval` false) is approved when asked if the date has space (the cap less the children signed up who did not say Can't Attend for it, unless they came anyway as a linked walk-in, the approved drop-ins on it and the walk-ins not yet linked to a child on it), the family could register for the session now (`junior_sign_up`'s member and public openings; a drop-in-only session has none), and no other child of the account already holds an approved drop-in on that class; anything else, and every date in a program that needs approval (Elite, Junior Elite), waits for Tara as before, and only those dates are in her `dropin_request` alert. A date approved at once sends the parent her approval words (`dropin_approved`) and is charged like any approved drop-in; reads the family's bookings and Elite days. Tara writes, publishes and cancels sessions and days off, adds or removes a child past the cap, sets one child's price, approves or declines each drop-in date (an approval tells the parent in her words through the internal `junior_dropin_approved_text`, a decline in the words John approved 2026-12-10, "Quinn's drop-in on Mon Jan 11 wasn't approved."; every sign-up that goes through, the parent's or hers, tells the parent through the trigger function `junior_signup_notice`, 20261210000006), marks a no-show, charges with her tap (a pending `session_fee` / `dropin_fee` row that `stripe-charge` sends), and reads her roster, drop-ins, each date against the cap and every held, declined or disputed junior fee with its id. `remove_my_child` also waits for a running sign-up or a drop-in to come. |
| Tara's answers of 2026-12-26 (20261228000001 to 20261228000005) | Decision 0072. **She is told** of an account deleted with an upcoming spot (`delete_my_account`, one notice per spot) or an approved drop-in (the trigger function `accounts_deleted_cancel_junior`), always as "Deleted Player", and of an approved drop-in a parent cancels (`junior_cancel_dropin`); the sentence is the internal `player_canceled_text`. **Day and time** in the canceled and spot-opened notices: the internal `clinic_with_time`. Neither has a client grant. |
| `admin_junior_signup_requests`, `admin_decide_signup`, `junior_cancel_signup` | Decision 0073 (20261226000002): in a program that needs approval a sign-up waits for Tara (`requested`). Hers: the list (child, age, program, day, parent and phone, how full the session is; requests first, then the ones she declined; one session or all) and one yes or no, a conditional update that refuses a second answer (`signup_not_open`). The parent's: cancel while it waits. The trigger `junior_signup_approved_notice` sends a yes the same notice as any sign-up; `junior_sign_up` refuses a session she said no to (`signup_declined`) while that no stands: `junior_no_stands`, internal, is false once she approves the child for the program later. After the last class neither answer is taken (`session_over`). `junior_session_signups` gained `never_in` (a request until a yes, kept off the roster), `decided_at` and `decided_by`; one row per child and session that is not canceled |
| `admin_set_program_shown_ages` | The ages parents read for a program, when they differ from the ages that decide who fits (20261228000011); its own function so an older open page cannot wipe it |
| `admin_child_waivers` | Every child's waiver answer in one read, for the Players list (20261228000010); one request per child before |
| `admin_junior_fees_not_charged` | Junior fees she could charge now and has not (20261228000008), one row per class day once it has ended, a session's sign-ups under its first class; Action Needed on the laptop shows them with Open |
| The audit of 2026-12-23 (20261223000001 to 20261223000013) | **Refund, new price, charge again**: when Tara sets a different price after a full refund, `admin_set_registration_price`, `admin_set_signup_price` and `admin_set_dropin_price` stamp the old fee's `payments.replaced_at` (internal `payments_price_changed`), so the booking owes the new price; the three one-live-fee indexes skip replaced rows, a refund alone still owes nothing, and if the refund later fails the trigger `payments_refund_undone` makes the first fee count again, cancels a new one not yet sent and holds one that may have reached Stripe. A refund leaves a booking paid when another fee has paid for it (internal `payments_paid_by_another`). **Canceled session**: `admin_cancel_junior_session` tells each family still on it and every pro once, in `cancel_clinic`'s words, cancels a fee never sent, holds one that may have reached Stripe for her to look up, and `admin_junior_fees_to_follow_up` lists a paid fee of a canceled booking as `paid_canceled` until it is refunded. **Board report**: `admin_board_report_clinics` has one row per juniors session, dated by its first class. **Late door**: `request_late_spot` asks for a card as Register does and keeps 280 characters; `resolve_late_request` refuses to approve once the clinic is over (`clinic_ended`); `admin_decide_dropin` still approves after the class, so she can charge a child who played, and then tells the parent nothing. **Cancels**: `cancel_registration` refuses a player's own cancel of a You're In! spot once the clinic has started (`clinic_already_started`) and, like `respond_to_invitation`, returns `invited_when_full` empty to a player; `admin_cancel_signup` and `admin_cancel_dropin` (Tara takes back an approved or requested drop-in, with its walk-in) cancel a fee never sent and refuse a live one (`charged_refund_first`). **Deletion**: the trigger `accounts_deleted_forget_words` (internal `forget_account_words`) blanks the family's walk-ins, their own cancel notes, late-request messages and court partner names, and closes a waiting late request; `place_player` refuses a deleted account. **Small ones**: `search_players` finds "First Last"; `pro_mark_late_cancel` on a child is `not_authorized`; `admin_junior_dropins` ends with `walkin_note`; `send_clinic_message` refuses `message_empty` and, past 2,000 characters, `message_too_long`; names are cut at 60 characters and an account's phone at 40; once courts are live, seeing and canceling your own court booking needs only your account (internal `court_require_booker`). |
| `junior_programs_for_child`, `admin_junior_age_check` | Decision 0065 (20261207000001). A program's ages, read from Tara's own `age_guidance` text by the internal `junior_age_range` and `junior_age_fits` ("Ages 3-6", "Ages 10+"; anything else hides nothing; the age on New York's date), decide who sees it, and Tara's approval (`junior_program_approved`) stands over them: `junior_programs_for_child` lists a child's programs inside their age or already theirs, and `junior_sessions_for_child` and `junior_clinics_for_child` leave out the rest. The trigger `guard_junior_age` refuses a parent's sign-up, drop-in, registration or late request outside the ages (`age_out_of_range`); Tara is exempt, and her laptop Add asks `admin_junior_age_check` first and confirms ("Add anyway"). |
| `request_program_approval` (third argument `p_note`), `admin_program_approvals` (`request_note`), `pro_today`, `pro_week` (`adult_rating`) | Decision 0066 (20261207000002). Programs listed in Tara's order by the internal `junior_program_rank` (the ball in the name) and `junior_program_day` (the weekday in the name). A parent's note with a request for approval, read by Tara only, cleared by the trigger `clear_request_notes_on_delete` when the account is deleted; the 1.1.0 app's two-argument call still works. A pro sees each adult's NTRP rating on Today and the week. |
| `pro_today`, `pro_week` (`is_member`) | Tara, 2026-12-10 (20261210000004): "Pros should see if players are members or nonmembers (along with rating)." The player's member status now, not the sign-up snapshot; the app shows Member or Non-member after the rating. |
| `pro_today`, `pro_week`, the 105 rounds, courts and Came / No-show (children) | Launch checklist J10 (20261211000001): a child on an Elite day (a juniors clinic) is on a pro's screens as an adult is, and a pro seats, courts and marks them. The five guards of decision 0061 moved together; `pro_role` r10 pins all of them. No age or phone: those stay on the session rows. |
| `admin_junior_session_roster` (`no_shows`) | Launch checklist J11 (20261211000002): Tara's session roster lists the class dates a pro marked a child No-show, beside Can't Attend; a date set back to Came is not listed (the row is kept). Shown on her laptop as "No-show: Jan 11."; probe `pros_juniors_week` w7. |
| `tara_text_phone`, `admin_set_tara_text_phone` | Tara's spec of 2026-11-07 (section 02) and John's A1 (20261211000003): the number a parent's Text Tara for Faster Approval goes to, typed once on her laptop's Juniors tab ("Your texting number"), digits only, a US number; any signed-in account reads it, nobody signed out. Empty: no button in the app or on the members' site. |
| `admin_message_junior_session`, `admin_junior_session_message_count` (`junior_session_recipients`, internal) | Spec 02 ("Tara messages the entire group with the makeup date") and John's C1 (20261211000003): every parent with a child signed up or an approved drop-in still to come, and every pro, once each, never a deleted account or Tara; her typed words as a `clinic_message`. Her laptop's Message the group reads back the count first. |
| `text_tara_and_session_message` | 20261211000003, from spec 02 and John's A1 and C1: nobody signed out reads the number; only Tara sets it, as digits, a US number, empty clears; the group is the signed-up and still-to-come approved families and every pro, once each, never an asking or played drop-in, a canceled sign-up, a deleted account or Tara; refusals tell nobody; the recipient rule is no client's to call. Each rule was broken once and its rows went red. |
| `tara_request_notifications` | 20261211000004, issue #203 ask 1: a parent's new program approval request and a drop-in call that creates a date tell every admin once each (`program_request`, `dropin_request`, about the child), in the default words, never the parent's note; a second tap, an added note, a request after a decision, Tara's preapproval, a repeated date and a refusal tell nobody, and no one but the admins is told; a day of the month below 10 has no leading zero (fixed 2038 dates); a parent is told about at most 10 times in 24 hours, program and drop-in requests together (add, ask, remove; ask, cancel, ask), the request still saving past the cap, notices 23 hours old still counting and 25 hours old not, and another parent's cap is their own. Each rule was broken once and its rows went red. |
| `level_check_enabled` | 20261106000002: the level check's on/off switch (`app_settings.level_check_enabled`). Off from 2026-11-06 (Tara: *"Turn off now!"*, the store app could not ask), on from 2026-11-27 (20261127000002), off again since 2026-11-30 (20261130000002); while off, `guard_clinic_level` lets everything through and both clinic views show `min_rating` as null. The seed turns it on locally and in CI so the gate stays tested. |
| `double_105_rule_enabled` | 20261125000001: the double-105 rule's on/off switch (`app_settings.double_105_rule_enabled`), asked only by `register_for_clinic`, no client EXECUTE. Off on hosted from 2026-11-25 (Tara: *"let's allow them to register for both 105's"*); a missing row means on. The seed turns it on locally and in CI so the rule stays tested. |
| `apply_default_clinic_close`, `apply_default_clinic_pricing` | Trigger functions on `clinics`: fill `closes_at` (3 hours before start) and the two prices (`default_price_cents`; non-member 90 minutes was $30 from 2026-11-05 to 11-07, 20261105000001, and is $28 again, 20261107000001) when a clinic is written without them. |
| `admin_player_history` | A player's history at a glance (decision 0027 §1; 20260928800001; `canceled` added by 20261012000001, decision 0040: every cancel the player made herself, You're In! or the Pool, plus every late cancel whoever marked it, never Tara's plain Remove): per player, clinics played (the board report's attended: You're In!, not a no-show, clinic ended and not canceled), no-shows (the same rows, flagged), late cancellations (in a clinic not canceled, counted when they happen) and the start of the last clinic played. Every player with no argument, one player with `p_player`; a row of zeros is "New". Nothing in a canceled clinic counts. |
| `admin_copy_week` | Copy to next week (decision 0027 §2; 20260928800002): every clinic of the service week starting on `p_week_start` (a Sunday, else `not_a_sunday`), canceled ones aside, copied to the next week as drafts on the same New York wall clock (local time plus 7 days, never 168 hours); windows, close and prices recomputed for the new date as for any new clinic; registrations, courts and messages never copied. Skips a clinic whose copy exists (same name, same start, not canceled), under an advisory lock on the target week, so a double click makes nothing twice; returns `(created, skipped)`. |
| `publish_news` | Publish a draft post. |
| `admin_charge_registration`, `admin_refund_payment` | Insert `pending` ledger rows for the Stripe edge functions to execute; refuse while `payments_enabled` is false. Since 20260927100001, **one fee per player per clinic**: a charge is refused (`already_charged`) while the player holds a live fee in that clinic on any of their rows, of any kind (live = pending, processing, or succeeded and not refunded in full), checked under a per player-and-clinic advisory lock. |
| `admin_set_no_show`, `admin_charge_clinic` | Came or No-show on a You're In! row, refused once that row holds a live fee (`charged_refund_first`: refund first; since 20260928600001 the transition itself is the internal `registration_set_no_show`, shared with the pro's call, as `admin_mark_late_cancel`'s is `registration_mark_late_cancel`); her one tap per ended clinic (decision 0012; no screen calls it since decision 0037, and since 20261012000001 it charges exactly what `money_rows` owes), which refuses a canceled clinic (`clinic_canceled`), skips a late cancel when the same player holds a You're In! row there, and locks the clinic's rows while it charges (20260927100001). Since 20260927300001 it refuses a clinic that ended before `app_settings.payments_enabled_at`, and every clinic while that is empty (`clinic_before_payments`), and skips a row Tara marked Paid that holds no live fee. |
| `admin_set_fee_waived` | Waive, decision 0040 (20261012000001): Tara waives or restores the fee of a late cancel that holds no live charge, stamping `registrations.fee_waived_at`; `money_rows` owes nothing for a waived row, so the Charge button, the Money tab and Action Needed drop it together. Anything else is `not_waivable` (after a charge, refund instead). Locks the clinic `FOR SHARE` and the registration `FOR UPDATE`, the order `admin_charge_player` takes, so a Waive and a Charge at the same instant never both land (`waive_charge_race.sh`) |
| `admin_fees_due`, `admin_charge_player` | Decision 0037 (20261002000001): who on a clinic owes a fee now (the rows `money_rows(p_clinic)` calls not_charged or declined; since the sql-auditor's 2026-10-04 review money_rows counts published clinics only and one late fee per person, and takes an optional clinic, with kind, amount and whether a card is saved; empty while payments are off), and one person's fee on Tara's tap: Charge clinic's refusals for the clinic, then `already_charged`, `not_owed` or `no_card_on_file`, then one pending row through `admin_charge_registration`, which the screen then hands to `stripe-charge`. The phone and the laptop draw a Charge button for exactly the listed rows; Charge clinic is no longer on either screen but `admin_charge_clinic` stays on the server, unused |
| `admin_resolve_decline` | Tara's **Resolved** on a declined card she will not chase (decision 0024, question 83; 20260928700001): stamps `resolved_at` / `resolved_by` on a failed, unresolved charge (never a refund), which takes it out of Action Needed and the Declined figures; anything else is `decline_not_open`. The ledger keeps the charge, and the player's card stays declined. |
| `admin_board_share_percent`, `admin_set_board_share_percent` | Tara reads and sets Foxcroft's share on the Money tab (0 to 25, one decimal); `admin_board_report` uses it through the internal `board_share_percent()` (20260929000004, question 101) |
| `admin_app_link_visits` | Tara's QR and link open counts per day (decision 0031); `record_app_link_visit` is its internal writer, service_role only |
| `resend_failed_pushes` | Run every five minutes by pg_cron, callable by no client: posts the last hour's notifications that failed for a passing reason to the `push` function again, at most 200 a run (20270101000001). `scripts/check-production-health.sh` says when the job stops. |
| `report_app_diagnostic`, `admin_app_diagnostics` | Crash reports (decision 0035, 20261014000001). The first is the phone's one write, callable by any signed-in account: the account is `auth.uid()`, never a parameter; refuses `not_authenticated`, `account_not_found`, `invalid_kind` (not crash, hang, cpu, disk or launch), `payload_too_large` (over 65536 bytes of `payload::text`) and `too_many_reports` (the 21st in a rolling 24 hours, counted under a per-account advisory lock), which the phone drops silently. The second is the admin's read (not a pro's), newest first, `p_limit` clamped to 1 to 500 (default 100), with no account, name or email (20261014000002). `purge_app_diagnostics` is not a client RPC: the nightly retention job's, no client EXECUTE, returns `(unlinked, deleted)` |
| `report_app_version`, `admin_app_versions` | App versions (20261130000005). The first is the phone's fire-and-forget write after every profile load (sign-in, launch, return to the app): upserts the caller's own row (`auth.uid()`, never a parameter); refuses `not_authenticated`, `invalid_version` and `invalid_build` (not 1 to 4 dot-separated numbers without a leading zero, or over 20 characters; a null build is fine), and `account_not_found` (a deleted account, read `FOR SHARE` so a report cannot land after a deletion in flight). The second is Tara's (not a pro's): each version with how many live accounts last reported it, newest first by number; counts only, no account |
| `admin_message_everyone`, `admin_everyone_count`, `everyone_recipients` | Message everyone (20261130000006; John, 2026-11-30). `admin_message_everyone(audience, body)`: Tara (`require_admin`, first) tells every account in the audience once, a `clinic_message` notification through `notify_account` (so it is pushed), entity `player` naming the recipient's own adult player (NULL for an account with no player), nothing kept on a clinic; returns how many were told. Audience `members` (an active member player), `nonmembers` (active players, none a member) or `everyone` (also accounts with no active player, such as a pro); anything else `invalid_audience`. Deleted accounts and the sender never. Body trimmed of spaces and line breaks, `message_empty`, over 2000 `message_too_long`. Each recipient's account row is taken `FOR SHARE` in the query that picks it, so a deletion in flight is waited for. `admin_everyone_count(audience)`: the number the read-back shows. Both read `everyone_recipients`, the one rule, which no client may call. |
| `admin_resolve_held_payment` | Tara records what Stripe shows for a held charge (processing with `idempotency_error` or `retry_window_passed`, which `stripe-charge` will never retry): `succeeded` (through the same Paid trigger the webhook fires) or `canceled` (frees the charge). Anything else is `payment_not_held` (20260927300003). |
| `revenue_summary` | The four numbers and the money (section 7). Since 2026-09-27 the web admin reads only its four counts; the money comes from `admin_money_summary`. Kept (hard rule 6). |
| `admin_money_summary`, `admin_money_clinics`, `admin_money_declined` | The Money numbers from the ledger (20260927100003): charged (succeeded fees minus their succeeded refunds, all time: the board report's collected without dates), declined and not charged yet for ended, not canceled clinics; per clinic, with how many not-charged players have a card (how many Charge buttons that clinic still shows); and the declined list with the cardholder's name, the clinic and Stripe's code. One definition, the internal `money_rows()`, which the three only aggregate. Since 20260927300001 only clinics ending at or after `payments_enabled_at` owe anything, a row Tara marked Paid with no live fee is settled, the declined list carries `account_deleted` (Action Needed leaves those out), and the web's This week tab keeps exactly the clinics these say are chargeable or declined. Since 20260928200001 charged also subtracts what Stripe withdrew for every **lost dispute** on a fee it counts (`dispute_withdrawn_cents`, so a charge already refunded loses nothing twice); open and won disputes subtract nothing, and `money_rows` is unchanged, so a lost dispute keeps the fee charged and no Charge tap charges that player again. Since 20260928700001 `money_rows` gives a declined row whose failed charge Tara marked Resolved the state `resolved`, counted nowhere (like `settled`), and returns that failed charge's id (`failed_payment_id`), which `admin_money_declined` hands on as `payment_id` for her Resolved button. |
| `admin_money_disputes` | Open chargebacks (20260928200001): every payment whose `dispute_status` is not `won`, `lost` or `warning_closed`, with the cardholder's name, the clinic, the disputed amount, Stripe's reason, status and respond-by, soonest respond-by first; test-mode disputes by `payment_is_real`. Web and phone Action Needed show each as "{name} disputed a charge" with a link to Stripe. |
| `stripe_record_dispute` | Not a client RPC: `service_role` only, SECURITY INVOKER (20260928200001). `stripe-webhook`'s writer for `charge.dispute.created` / `.updated` / `.closed`: finds the fee by its PaymentIntent (never a refund row), else by the row the PaymentIntent's metadata names while that row has no PaymentIntent (a held charge Tara marked "Went through"), and writes the eight dispute columns unless the event is older than the one recorded, is a non-decision for a dispute already decided (won, lost, warning_closed), or is a different dispute on a payment whose dispute was lost (`second_dispute`: the lost one and its money stay). The guards are in the UPDATE's WHERE, so a concurrent delivery re-checks them on the locked row (`dispute_race.sh`). Answers `recorded`, `stale`, `second_dispute` or `no_payment`; never touches status, amount, the Paid flag or another row. |
| `calendar_feed_events` | Not a client RPC: `service_role` only, SECURITY INVOKER (20260929000003, decision 0029). The `calendar-feed` edge function's read: for a live token, the account's You're In! and Response Needed registrations in published clinics that ended at most 30 days ago, as `registration_id, status, clinic_name, starts_at, ends_at` and nothing else; `feed_not_found` (P0002) for an unknown token or a deleted account. |
| `stripe_cutover_to_live` | Not a client RPC: postgres and `service_role` only (20260927200001). Run once at the sandbox-to-live key swap: clears every account's Stripe customer and card summary, cancels ledger rows still pending or processing (`live_cutover`), marks rows with no recorded mode as test mode, records `app_settings.stripe_live_since`; refuses a second run (`already_live`) and refuses once a live payment exists (`live_payments_exist`). |
| `admin_board_report`, `admin_board_report_clinics` | The board report (Tara, 2026-09-26; 20260926000010): for New York dates `p_from..p_to` inclusive, attendances and distinct players by the `was_member` snapshot (You're In!, not a no-show, clinic ended and not canceled), clinics, fees due at the snapshot prices, card income net of refunds and, since 20260928200001, of lost disputes (clinic, late-cancel and no-show fees), and Foxcroft's share of each at `board_share_percent()` (10 until Tara changes it, question 101), rounded half up; the second returns the same per clinic, adding up to the first. `invalid_period` for a null or backwards range. The base is question 73 (answered). |
| `admin_create_review_link`, `admin_review_responses` | Tara's review page (section 8): mint a link token with a label; list every saved response newest first, revoked links included (archive, never delete). |

**Courts** (decision 0058, 20261211000005; the rules are settings in `app_settings`, `court_*` and `courts_live`): a member reads `court_day(date)` (hours, and per court the taken times; never who or why, a clinic or a block looks like any booking, only the caller's own is marked with its id), books with `book_court` (members only, 60 or 90 minutes on :00 or :30, inside the hours, up to 7 days ahead with a day opening at 7:00 AM New York, 1 a day and 2 upcoming, never over a booking, a block or a clinic's courts), cancels their own before it starts with `cancel_court_booking`, and lists theirs with `my_court_bookings`. All refuse `courts_not_live` until `courts_live` is on, which Tara cannot do: `admin_set_court_settings` refuses the key (`courts_live_locked`), so only a migration John approves turns it on. The exception is a tester: an account on `court_testers` that is a member or an admin uses the member side before the switch (John, 2026-11-16, TestFlight testers only until he is sure). `courts_available_for_me` says whether the member side would answer the caller; the app shows Book a Court only on a TestFlight install when it is true. Tara keeps the list with `admin_set_court_tester` (taking someone off stamps `removed_at`) and reads it with `admin_court_testers`. A published clinic holds one court per 4 spots counted down from court 5 plus every court anyone is on (its You're In! rows and its 105 rounds). A day opens at `court_day_opens(day)`, an internal helper. Tara: `admin_court_day` (names, reasons, clinics, her own `admin_note`), `admin_block_courts` (lists the bookings under a block, cancels none), `admin_remove_court_block`, `admin_book_court` (for anyone, outside the member rules, never over another hold or on a court out of use; her note is `admin_note`, never read back to the member), `admin_cancel_court_booking`, `admin_set_court_settings` and `admin_set_court_hours` (each value checked, court settings only). Every court write takes one advisory lock (`court_write_lock`), so overlaps and limits are decided in turn.

**Internal** (`notify_account`, `admin_account_ids`, and since 20260927100001 `registration_has_live_fee` and `player_has_live_fee`, the live-fee test, and since 20260927100003 `money_rows`, the Money tab's one definition, and since 20260927300001 `payments_enabled_at` and `payment_is_real`, and since 20261011000001 `clean_player_note`, the note's one rule (trimmed, blank is none, more than 300 characters `note_too_long`); and the trigger functions, among them since 20260928700001 `payments_card_decline` and `accounts_card_decline`) is executable by no
client role. Helper functions used by defaults and views (`service_week_start`,
`member_opens_at`, `public_opens_at`, `default_closes_at`,
`default_price_cents`, `player_age`, `new_york_date`) and the settings readers
(`payment_instructions`, `payments_enabled`, `cancel_cutoff_hours`) are
granted to `authenticated` only. `scripts/hosted-smoke-functions.txt`, which `scripts/gen-smoke-functions.sh` writes from the schema, lists every non-trigger function in `public` (113 lines on 2026-10-12).

Every SECURITY DEFINER function pins `search_path`; the probe suite asserts it
for all of them.

---

## 6. The registration model (the one place software decides capacity)

**Service-week windows.** Registration opens per **service week**
(Sunday-Saturday, `America/New_York`), not per clinic (decision 0001).
Members: 8:00 AM the Thursday before; everyone: 12:00 noon the Friday, 28 hours
later (decision 0046; 8:00 AM until 2026-11-01). A member registering after the
public open goes to the Waitlist (decision 0050). Stored per clinic so Tara can override,
defaulted by trigger. Registration **closes 3 hours before start**
(`closes_at`, also a trigger default); after that a player can only ask, via
`request_late_spot`, and Tara answers.

**The capacity decision.** Capacity is decided for a player inside one
transaction with the clinic row locked, because two members tapping Register
in the same second must not both land a spot. Four functions do it, all
counting You're In! plus live guests (`clinic_taken`, decision 0052):
`register_for_clinic`, `request_late_spot`, `resolve_late_request` and
`respond_to_invitation` (an Accept at the cap, decision 0054). `resolve_late_request`
goes past it on Tara's yes (decision 0072), and her
`place_player` has no capacity check. A partial unique
index allows at most one live registration per player per clinic, so a retry is
idempotent. `tests/sql/capacity_race.sh` races it for real, and since
2026-09-28 also checks that every racer got the one notification matching the
status they ended with (#1 in, #5 pooled).

**Juniors sessions decide their cap the same way** (decision 0063):
`junior_sign_up` is the only place a parent's booking takes a place in a
school-year session, under the session row's `FOR UPDATE` lock; full is
`session_full`, with no waitlist. Drop-in requests take no place; Tara's
approval and `admin_add_to_session` are never capped. Raced by
`tests/sql/junior_capacity_race.sh`. In a program that needs approval a child
she has not approved gets a `requested` sign-up instead (decision 0073), which
takes no place; her yes (`admin_decide_signup`) takes the same session lock
and is never capped either. Her answer against the parent's cancel is raced by
`tests/sql/signup_answer_race.sh`. Since decision 0070 a drop-in date in a
program that needs no approval takes a place when it has one:
`junior_request_dropins` counts the date's space under the same `FOR UPDATE`
lock on the session row (it was `FOR SHARE`), so two parents asking for the
last place at once get one approved and one waiting for Tara;
`admin_decide_dropin` takes the same lock before its update, so her Approve
and a parent's date approved at once are counted one after the other.
Raced by `tests/sql/junior_dropin_space_race.sh`. An Elite day is a juniors clinic, so
`register_for_clinic` decides it as above.

**Nothing auto-promotes.** A spot opening does not pull the next person in.
Before clinic day Tara's Move In is the confirmation; on clinic day she invites
and the player accepts or declines; both are conditional updates so a
race with her canceling resolves cleanly (hard rules 2 and 3).

---

## 7. Payments, pricing, and the revenue report

Decision 0003 put Zelle and Venmo outside the app; decision 0013 §3
(2026-09-21) closed that path: `zelle_allowed` is `false`, the card is the only
way to pay, and the Paid toggle and unpaid reminder are hidden on both admin
surfaces while it stays false. The app still gives Tara a report. Prices are member/non-member by length: $18 /
$23 for 60 minutes, $22 / $28 for 90. At registration the price, membership and
duration are **snapshotted** onto the row (decision 0002). A Paid or charged
row, and any row in a clinic already over, keeps its snapshot; Tara's price
change (decision 0053) or membership change (decision 0055) moves only rows not
yet Paid or charged. `revenue_summary()` returns
the four counts, expected, collected and outstanding; `revenue_by_clinic` and
`revenue_by_segment` break it down. Only `status = 'in'` counts. Its money columns
are the Zelle era's (the Paid flag, future and canceled clinics included), so
since 2026-09-27 the Money tab shows `admin_money_summary` instead: charged,
declined, not charged yet, from the ledger, for ended clinics that were not
canceled.

Decision 0012 (2026-09-16), amended by 0013 (2026-09-21: no courtesy, 3 hours, card only), is Tara's cancellation policy in code: a courtesy late cancellation per player per `courtesy_cancel_days` (now 0, so never), applied by `cancel_registration` (`registrations.courtesy_used`); no-shows marked by `admin_set_no_show` (`registrations.no_show`); every card charged after the clinic by her tap, since decision 0037 one person at a time (`admin_fees_due` lists who owes, `admin_charge_player` makes that person's one pending ledger row: clinic fee for an attendee, full fee for a no-show or a late cancel she has not waived, decision 0040), never more than one live fee per player per clinic (20260927100001: a no-show flip under a charge is refused until refunded, a late cancel beside a You're In! row for the same player is skipped, a canceled clinic is refused); `register_for_clinic` raises `card_required` once payments are on (`card_required` setting); the player's own `players.level_note`, read by Tara only, written at sign-up (`create_my_account`) or on Edit details; `my_courtesy_available` tells the cancel sheet which of her sentences to show. Probe `cancellation_policy`. Decision 0009 (2026-09-12) adds card payments alongside Zelle: a `payments`
ledger, admin RPCs that charge and refund, and `payments_ledger`, the admin's
read of it with the player and clinic named. Three Deno edge functions do the
Stripe half with `service_role`: `stripe-setup-intent` (customer + SetupIntent
for PaymentSheet; a stored customer Stripe does not have, as every sandbox
customer is after the live swap, is replaced and its stale card summary
cleared), `stripe-webhook` (the only writer of card summaries and
ledger outcomes; records the signed event's `livemode`, and attaches a payment
event that beat stripe-charge to the row named in the PaymentIntent's
metadata in the same single UPDATE as the match by id, answering 500 when an
event naming our row records nothing (2026-11-14); stores the PaymentMethod id with the summary and clears the summary
when `payment_method.detached` names that exact PaymentMethod, 2026-10-13), `stripe-charge` (each pending row becomes one off-session
PaymentIntent or Refund, idempotency key per row, claim-then-call so a crash
never double-charges; only a decline, a request Stripe refused or our own
refusal marks a row failed, while anything that may have reached Stripe goes
back to pending for a retry under the same key, and a sweep returns rows a dead
call left in processing without an id; the rule is
`supabase/functions/_shared/stripe-errors.ts`; a deleted account is never
charged). `delete-account` deletes the Stripe customer before it removes the
sign-in. Switched on 2026-10-14 by `20261014000005_payments_on.sql` (checklist
A9); the seed switches it off again locally and in CI. Tara's policy answers are
decisions 0012 and 0013. `tests/stripe/run.sh` proves the
pipeline against stripe-mock.

Payouts and chargebacks (2026-09-28, approved by Alex 2026-09-27, so Tara need
not open Stripe day to day). `stripe-payouts` (admin JWT, `is_admin()` asked as
the caller, read-only) answers the Money tab's **Payouts** card from
`balance.retrieve()` and the last ten `payouts.list()`: available, pending, the
next deposit and recent ones, each payout cut to amount, currency, bank day and
status (never its bank account). `stripe-webhook` records `charge.dispute.*`
events on the disputed fee through `stripe_record_dispute`, which is safe
against Stripe's out-of-order and repeated deliveries; `admin_money_disputes`
lists the open ones for Action Needed on both admin surfaces. A **lost**
dispute is money that left, so Charged and the board report's Collected
subtract what Stripe withdrew for it, read from the dispute's own balance
transactions (pinned by hand-worked values in `money_reports`); an open one is
shown, not subtracted; and a lost one never lets a Charge tap charge the same
player again (`money_since_payments_on`). The ledger holds one dispute per
payment: a second dispute after a lost one is kept out and logged, and Stripe's
own dispute email still reaches the account. Stripe's dispute fee is not in the
ledger, like every Stripe fee. Stripe sends these events only if the webhook
endpoint in Stripe's dashboard subscribes to them.

Decision 0010 (2026-09-12), superseded on both numbers: `cancel_cutoff_hours`
is **3** (decision 0013 §2) and the note is optional (decision 0012). Before
the cutoff any cancel is free; inside it the full fee applies and
`cancel_registration(p_registration, p_note)` stamps `late_cancel` + the
optional `cancel_note` on the row. Pool and Response
Needed drop-outs and Tara's own removals are never late; since 2026-09-27 she records a late one on purpose with `admin_mark_late_cancel` (her 2026-09-22 answer: pros "can label them as no show, late cancellation"). The app judges
nothing and charges nobody on its own: the note rides in her notification and
shows on the roster, and any charge is her tap. Answered: Q38–42 on
2026-09-16 (decision 0012) and Q43–47 on 2026-09-21 (decision 0013). Question
56, her policy block's wording, was withdrawn on 2026-09-27: the block is not
shown. A late cancel stays on her roster with a red "Late cancellation" flag,
off You're In! and the court sheet, and she charges it after the clinic or
waives it (questions 81 and 106, decision 0040).

---

## 8. The web admin

`web/` is static files and no build step: `index.html`, `reset.html`,
`review.html`, `privacy.html`, the member QR code's pages (`web/app/index.html`,
the one link the code says, forwarding to the install link in `web/app/target.js`;
`web/qr.html`, Tara's printable card; `web/app-qr.svg` and `web/app-qr.png`, drawn and
decode-checked by `scripts/make-qr.swift`; `web/gator.png`, the mark on navy, and `web/gator-tile.png`, on light pages, both written with the app icon and the in-app mark by `scripts/make-logo-assets.py` from `clubs/fxe/logo.webp`, decision 0032), `web/sheet.html`
(a clinic's court sheet to print, decision 0027 §3), `play/` (the members' website, decision 0043), `support.html`, `vercel.json` (redirects: `fxeclinics.com` and `/play` to `/play/`, `/app` to `/app/`), `config.js` (which picks local vs hosted by hostname), `club.js` (this club's name, coach and links, written by `scripts/apply-club.py`, decision 0074), `tokens.css`,
seven small modules the admin page imports (`week.js`: the service week and which
clinics This week lists; `read.js`: reads that page past PostgREST's 1000-row
cap; `saved-messages.js`: Tara's saved messages in the Message dialog;
`message-photos.js`: the photos on a clinic's message, below;
`juniors.js`: the Juniors tab, its Program requests row in Action Needed and
the programs a child holds on the Players tab, decision 0061;
`junior-sessions.js`: the tab's Sessions, one session's classes, roster and
drop-ins, and the Drop-in requests and Junior fees cards in Action Needed,
decision 0063; `courts.js`: the Courts tab, decision 0058: a day of the five
courts from `admin_court_day`, Book a court, Block courts listing the bookings
under a block, a warning for every booking a clinic or block overlaps, and
Court rules with the members switch shown locked, the hours and the TestFlight
testers), `fresh.js` with `version.js`: a page left open, Tara's or a member's,
notices a newer deploy and reloads itself, or offers Refresh when something is
half done (`scripts/deploy-web.sh` writes the version), and `vendor/supabase-js.js`, plus the Playwright tooling (`package.json`,
`playwright.config.mjs`, `tests/`). **supabase-js is vendored**, never loaded
from a CDN (MVP audit 2026-09-27, item 17; it came from esm.sh at a floating
`@2` until then): the npm package's own browser bundle at the exact version
pinned in `web/package.json`, written by `scripts/vendor-supabase-js.sh` and
checked byte for byte against the installed package in the `web-browser-tests`
job, so a Dependabot bump is red until the file is regenerated. Hosted on
Vercel. Every merge to `main` that touches `web/` deploys itself
(`deploy-web.yml`, D16; `scripts/deploy-web.sh` is the manual fallback) and
checks every live page, script and stylesheet against the working tree byte
for byte; the Git repo is deliberately **not** connected, because preview deploys would point at Tara's live data. It signs
in with the same publishable key as the phone and calls the same RPCs; the
only gate is `is_admin()` in Postgres. The design record, including why there
is no application server, is `docs/web-admin.md`.

The members' site (`web/play/play.js`) is the player side in a browser and
reads only what the app reads. For a parent it also carries juniors: My
Children, a child's page, the junior waiver per child and Request Approval
(phase 1, decision 0061), and since 2026-12-02 the child's **Sessions**
(phase 2, decision 0063): each session from `junior_sessions_for_child` with
its weekday, dates, days off, Charlotte times and the child's own two prices
(the server picks member or non-member by the family), and one action:
Register for Session (`junior_sign_up`), the opening time, Drop-in only, or
You're In! with Can't Attend (`junior_cant_attend`). Where Tara approves first,
Register leaves the sign-up waiting (decision 0073): her line and a Cancel
(`junior_cancel_signup`) on the card and in Bookings, and after a no one line
that says so. On every session the
child is not signed up for, Tara's line that drop-ins are only when there is
space, the class dates still to come to pick (only the open ones on a session that opens week by week, decision 0071;
with none open yet, `dropins_open_later` and Tara's line saying when they do,
decision 0072), Request Drop-In
(`junior_request_dropins`, all or none; Drop In for a program that needs
no approval, with "Tara will confirm each date." only while a date waits
for her, decision 0070) and each
date asked for with its
state and a Cancel before class (`junior_cancel_dropin`). My Children lists
the family's bookings (`my_junior_bookings`). Nothing on these pages is a cap,
a count or another child, because no read returns one (hard rule 1); a full
session is the server's `session_full`, said in words. A refusal for the card
opens the card step, whose Close returns to the child. Elite days
(`junior_clinics_for_child`) show on the child's page too, with Register,
since 2026-12-09; Tara makes one with New clinic, Audience Juniors, then the
program (launch checklist J8).

Built: clinics from templates (with save-as-template), edit, publish, cancel,
rosters with courts and paid, walk-up, message audiences, one-tap unpaid
reminder, Action Needed (late requests, unread cancellations and replies),
Money, the player directory with private notes, sign-up (Tara's email
self-promotes) and password reset. Added 2026-09-28 (decision 0025): a Pro box
on each Players row of a live member or pro account, calling `admin_set_pro`
and re-reading the list after every change; the account id and role come
from `players` and `accounts` under their `is_admin()` policies. A pro who
signs in here is turned away like any member (the page signs out every role
but `admin`). Added 2026-09-10: tabs (then This week,
Players and Money; Sign-ups, Juniors and Courts came later; the last one is remembered per browser), canceled clinics hidden
behind a Show canceled toggle, and templates archived and restored through
`admin_set_template_archived` (Archive / Show archived / Restore) instead of
deleted. Added 2026-09-12: "Edited <date>" under every note, the card-payments
list on the Money tab from `payments_ledger`, and Charge fee / Charge late
cancel / Refund on the roster row, rendered only while `payments_enabled` is
true (the late-cancel note shows always); since decision 0037 the roster's
charge is one Charge $N per owing row (`admin_fees_due`, `admin_charge_player`,
then `stripe-charge`) and Refund sits on the card-payments list of the Money
tab. Added 2026-09-26: a **Board report**
card at the top of the Money tab (`admin_board_report` and
`admin_board_report_clinics`, with Download CSV and Print) for Tara's board
and its 10%, and "Declined: <reason>" on failed card payments from
`payments.failure_code`. Added 2026-09-27 (the MVP audit's money fixes):
**Late cancel** on a You're In! row inside the cutoff or later
(`admin_mark_late_cancel`, with an optional note); Action Needed rows for a
clinic that ended and is not charged yet (opening its roster, where the
per-person Charge buttons are, while payments are on) and for each declined card (since 2026-09-28 with **Resolved** beside it, which clears the row and leaves the charge on the card list marked "Resolved"); the Money line from
`admin_money_summary` (Charged, Declined, Not charged yet) with the declined
list and per-clinic rows from `admin_money_declined` and `admin_money_clinics`
(the four counts stay on `revenue_summary`). The Charge clinic button and
its summary were removed by decision 0037 (2026-10-02).
Also 2026-09-27 (MVP audit item 14): This week
lists clinics that end after the start of today in New York (since 2026-11-07,
Tara: earlier days only behind a drop-down; until then, after the current
service week began), plus, while payments are on, any older clinic where someone still
owes a fee; everything older sits behind **Show earlier**, under
an Earlier heading, newest first. Rosters are read only for the clinics on
screen, in registration order, a page at a time, and a failed read says
"Couldn't load clinics." rather than drawing empty rosters. A 429 from Supabase
Auth reads "Too many attempts: wait a minute and try again." Drag-and-drop
courts are deliberately not built until the dropdown has been used for real.
Added 2026-09-28: a **Payouts** card on the Money tab (from `stripe-payouts`:
Available, Pending, Next deposit, Recent deposits, "Test mode" in the sandbox,
"Stripe isn't connected yet." without a key; read at sign-in when Money is the
open tab and whenever the tab is opened, not on every reload), with the Stripe
link moved into it; "{name} disputed a charge" in Action Needed from
`admin_money_disputes`, with the clinic, the amount, the respond-by date and the
Stripe link; and "Disputed", "Dispute won", "Dispute lost" or "Dispute closed"
on a disputed card payment in the ledger. The same day fixed a crash found while
adding the dispute row: `loadActionNeeded`'s parameter was called `money`, which
shadowed the `money()` formatter, so the first open decline threw and the week
never drew (red on `main` in the new browser test, green after).
Also 2026-09-28, Tara's laptop tools (decision 0027): **the history line**
("12 played · 1 no-show · 2 late cancels", or "New") under every Waitlist
name and on every Players-tab row, from one `admin_player_history` call per
render read a page at a time, with "Last played <date>" on hover, read
leniently so an unreadable history shows no line rather than blanking the
week; **Copy to next week** on the This week tab (`admin_copy_week` for the
current service week, then "Copied 5 clinics to next week as drafts." or
"Nothing new to copy."; each draft is still published by its own button); and
**Court sheet**, a link on every clinic card that is not canceled, opening
`sheet.html?clinic=<id>` in a new tab: the name, day and time, the You're In!
players by court with their ratings, then No court yet, and a Print button the
printout leaves out. The sheet reads `clinics_admin`, `registrations_admin`
and `players` with the admin page's own session; a member reads nothing there.

Added 2026-09-28 (decision 0030): **Saved** in the Message dialog, her own
messages newest first, read fresh each time the dialog opens; choosing one
fills the box, **Save this message** keeps the box's text, **Remove** archives
one. `web/saved-messages.js` holds all of it.

Added 2026-12-31: **Add photos** in the Message dialog (`web/message-photos.js`).
The browser scales each picture to 1600 px and under 1 MB as an upright JPEG; on
**Yes, send** each goes to `clinic-photo-upload`, and the paths go with
`send_clinic_message`. A failed send keeps its paths, so nothing is uploaded
twice; after one that got no answer, the same message again is answered
`photo_in_use`, which means it went, and different words take fresh copies. One
player cannot carry photos: the button hides, and the recap says "With 0
photos." Members see them through `web/play/photos.js`. And **Sign-up closes**
in the clinic form: 3 hours before the start of a new clinic, the clinic's own
distance on an edit, or the time she types. It follows the start on New York's
clock, so "6 PM the day before" stays that across a clock change, and every save
sends it (`p_closes_at`), since a save with a start time and no close puts it
back to 3 hours.

Added 2026-10-02 to 2026-10-12: the player's note under the name on every
roster row (decision 0039; not on the printed court sheet, question 110); the
red "Late cancellation" flag on a late cancel in the Canceled list, and Waive
with Undo beside "Fee waived" while no charge is taken (`admin_set_fee_waived`,
decision 0040); and the history line counting cancels (decision 0040).

Added 2026-11-05 to 11-11: level requests in Action Needed and Approve for /
Remove on a player, and Tara's rating and gender pickers (0044, 0048); Invite
player and Message one player (0051); Add guest (0052); Change price and Charge
half (rain) (0053); Set price on a row and the 105 rounds (0054); and a fourth
tab, **Sign-ups**: every account that is not deleted and not staff, newest
first, with search and Download CSV (2026-11-08).

Added 2026-09-21: **Tara's review page lives here too.** `web/review.html`
is what `scripts/build-tara-review.py` writes by default (since 2026-10-12;
the old claude.ai artifact is history in `docs/archive/tara-review/`): the same three tabs,
opened as `review.html?t=<token>`, saving her answers to `review_responses`
through the `review-submit` edge function 1.5 s after every change and when
the page goes to the background, with a one-line status (Saving, Saved,
Couldn't save). She has no account, so the token in the URL is the
credential and the function runs with `verify_jwt = false`. Without a token
the page works from localStorage alone and says so. On the Players tab a
**Review links** card mints a link (`admin_create_review_link`, label plus
Copy) and lists every response (`admin_review_responses`) with a Show toggle
revealing the same summary text the page's Copy my answers produces.

---

## 9. Testing and CI

**SQL probes** in `tests/sql/`, 106 SQL probes, each printing PASS/FAIL rows,
plus 42 shell probes that race transactions, call the API, compare the grants or run Supabase's linter. `tests/run-probes.sh` prints its
own total and fails on silent SQL errors or a probe with zero assertions.
`tests/run-probes-selftest.sh` proves, without a database, that it reports a
FAIL or ERROR row in output bigger than a pipe buffer.
On the shared local database some lines are red for old reasons
(`scripts/probe-known-local-failures.txt`); `scripts/probe-new-failures.sh
<saved run>` names every other red line, whole, actual values included, so
a new row inside a probe already failing, or a new leak inside a grants row
already red, is not read as the old one; it refuses an unfinished run
(2026-12-11; `tests/probe-new-failures-selftest.sh`, in CI).
Every migration that adds a rule adds a probe that is **red first**.

| Probe | Asserts |
|---|---|
| `information_hiding` | A non-admin cannot read any of the nine hidden facts through any surface; since 20260927300002 including the rows `cancel_registration` and `respond_to_invitation` hand back (no court, no canceler) |
| `charge_each_player` | Decision 0037 from the rule: who owes on an ended, published clinic (came, no-show, late cancel, a declined card again, a sandbox fee after the live switch, a clinic that started before payments went on and ended after) and who does not (Waitlist, paid by hand, removed by Tara after the clinic, a draft, a refunded fee, a decline she resolved); one tap charges one person the kind money_rows names at the registration's price snapshot; a second tap, or a held charge, is `already_charged`; no card, not over (including under way), canceled, unpublished, before payments and payments off are refused; one late fee per person per clinic; a member and a pro can call neither; a removed player is not late and told nothing; EXECUTE for `authenticated` only. Red on three breaks (charging without asking what is owed, ignoring the payments switch, PUBLIC keeping EXECUTE) and, after the sql-auditor's 2026-10-04 cases, on drafts owing and on every late cancel owing, 42 checks |
| `money_rows_same_rule` | 20261229000001: `money_rows` finds live fees in one pass and must still agree with `player_has_live_fee`, which charging asks. 105 fees by hand (every status, live, test or unknown mode, seven refunds): 30 count with live payments on, 36 before; a fee on the player's other sign-up counts, another player's does not, a replaced fee still held does; one clinic reads as the whole list. Red under 12 deliberate breaks, one at a time |
| `money_since_payments_on` | 20260927300001 from the rule: a clinic that ended before `payments_enabled_at` owes nothing and Charge clinic refuses it (`clinic_before_payments`), one ending exactly at it owes, nothing owes while it is empty, a row Tara marked Paid is settled (not declined, not charged), a deleted account's decline is listed and flagged, the refund lookup index exists, both helpers internal. Red first on the old schema, 13 checks. Since 2026-09-28: a lost dispute leaves the fee charged, the clinic owes nothing, and Charge clinic answers already charged instead of charging again (red when `registration_has_live_fee` treats a lost dispute as money back) |
| `held_payments` | 20260927300003: `admin_resolve_held_payment` moves only a held row (a member is refused, an in-flight or already resolved row is `payment_not_held`, an unknown outcome `invalid_outcome`), went through marks paid, did not go through frees the charge; `first_attempted_at` unreadable and unwritable by clients. Red first, 14 checks |
| `privilege_escalation` | Self-promotion to admin fails three ways |
| `pro_role` | Decision 0025 from the rule, attacking: `pro_today`'s exact column list and rows (You're In! only, today by the New York date, including 22:30 tonight and never 22:30 last night, never the Pool, a draft or a canceled clinic, no email or phone); a pro's two marks today and refusals on any other day and on a Pool row; in a clinic Tara has charged, the charged row and an uncharged one answer alike (`clinic_locked`); every function that asks `is_admin()` or `require_admin()` refuses a pro and every admin view is empty to one, both enumerated from the catalog; a pro reads exactly what a member reads from every client-readable relation; `is_pro`, `require_pro` or `'pro'` appear only in the declared functions and in no policy or view, and nothing reads `role <> 'member'`; only Tara changes a role, only member <-> pro, never an admin's, a deleted account's or her own, with the trigger as backstop; a deleted pro is no pro; Tara keeps everything. Pins the seeded pro and the Today Drill's date inside its own transaction, and says so in one row (r0) when the committed seed drifted. Red first against twelve mutations, 2026-09-28, one of which exposed a blind spot in the first draft |
| `pro_mark_race.sh` | The pro's marks against what changes while they wait (20260928600001): Tara's cancel held open makes a mark wait and be refused `clinic_canceled` (red without the clinic `FOR SHARE`, marking a clinic being canceled); a fee landing on the row a mark waits for answers `clinic_locked`, never `charged_refund_first`; a fee landing on another row of the clinic is caught by the second look and the mark undone. Each red first, 2026-09-28 |
| `grants_are_explicit` | The whole privilege surface, enumerated: tables, views, functions, PUBLIC |
| `view_write_paths` | No view is writable by a client (owner-rights bypass) |
| `registration_window_rule`, `registration_windows` | Service-week math incl. DST, and every branch of `register_for_clinic` |
| `pricing_and_revenue` | Snapshot correctness and the report's totals |
| `create_my_account` | Sign-up creates rows, cannot impersonate, cannot self-promote, is idempotent |
| `admin_clinic_crud`, `templates_floor_bootstrap` | CRUD, template pricing, the date floor |
| `first_admin` | 20261231000001: nobody signs up as an admin, FXE's old typed-in address included; the step for a new club's coach makes that account one, nobody else, and leaves the guard on |
| `late_requests`, `player_directory` | The late path and the directory, including "a member cannot read their own note" and "a non-member cannot flip their own is_member column" |
| `audit_fixes_1012` | The 2026-10-12 audits: a length change reprices the clinic (people already in keep their price); canceling a clinic cancels its charges not yet sent (refunds still go); Past is only clinics she was in or canceled from, and a canceled clinic says so; a fee refunded in full reads refunded on the roster |
| `waive_charge_race.sh` | Decision 0040: a Waive and a Charge on one late cancel at the same instant never both land (Charge held then Waive: charged, not waived; Waive held then Charge: waived, no payment); red against the single-UPDATE Waive |
| `tara_answers_1012` | Decision 0040: a waived late cancel owes nothing anywhere and only a late cancel with no live charge can be waived, by Tara alone; Accept needs a saved card while payments are on and cards are required, and nothing moves on refusal; the history counts every cancel the player made plus every late cancel, not Tara's Remove |
| `registration_note` | Decision 0039: the player's note reaches Tara and the writer only (not another player, a pro or anon; exactly two views carry it), written at Register or by `set_my_registration_note` until the start on her own live spot, 300 at most, blank is none, erased with the account |
| `past_clinics` | `my_past_clinics`: own rows only, a future clinic is not past, Ken never sees Maria's row, no hidden column, select-only for the signed-in |
| `player_history` | Decision 0027 §1, from the rule on three fresh players: played, no-shows, late cancels and last played, where a no-show, a canceled clinic, a Waitlist or Response Needed row in an ended clinic, an early cancel and a clinic still to come count as nothing played, a late cancel counts before its clinic ends, one in a canceled clinic does not, and a clinic ending exactly now has ended; every player once, one player alone, no row for an unknown id, zeros for someone new; a member refused for the club and for herself (`not_authorized`), anon and PUBLIC hold no EXECUTE. Red first under five mutants (a no-show as played, a canceled clinic counted, no `require_admin`, `<` for `<=`, a late cancel only once ended). 17 checks; since the sql-auditor, a clinic in progress counts as nothing (red under `starts_at`: 3 played, 1 no-show) |
| `cancel_with_message` | `20261125000002` (Tara's next-update note, 2026-11-23): Tara's optional message follows `{clinic} has been canceled.` in the same notice and is kept on the clinic's board as a message to everyone; a player whose late request is still waiting is told too and the request is closed (declined); a blank message (spaces or line breaks) reads as before and posts nothing; over 500 characters is refused and nothing moves; the one-argument call the 1.0.4 app and the website make still cancels; a player's call on a live clinic changes nothing; a deleted account is not told; an account with a spot and a waiting request gets one notice; the one-argument function is gone, there is one `cancel_clinic` and anon cannot run it. Red first: `cancel_clinic(uuid, unknown) does not exist`. 16 checks |
| `pros_get_clinic_messages` | `20261130000004` (Tara, via John, 2026-11-27: "every pro sees every clinic message"): every pro is told of every message Tara sends to a clinic, once (a pro also on it as a player is not told twice), but not an Unpaid message (a pro never sees money) or one on a draft; the cancel notice with her message reaches every pro (`20261130000007`); a parent with two children is told once and both stay recipients; one player's message stays private; a deleted pro is told nothing. Red first on the every-audience row. 13 checks |
| `clinic_photos` | `20261202000001` (Tara, 2026-11-23: "able to add pictures to the message board for a clinic"; John's two rounds of 2026-12-01): the bucket is private, 1 MB, JPEG only, and no client changes, adds or removes a bucket; no client inserts a photo (Tara, a player, a pro, anon), nobody updates one, a player and anon cannot delete, Tara can, and a player cannot delete one she can download; the old three-argument call (named and positional) still sends, one `send_clinic_message`, anon cannot run it, a player cannot send; a missing object, another clinic's, another bucket's or a null path is `photo_not_found`, a duplicate `photo_duplicate`, a photo already sent `photo_in_use`, each leaving no message; an upper-case clinic id in the path sends; six photos are stored in order and still notify; by download, You're In! sees all six of an In message, the Waitlist none but an everyone photo, someone not on the clinic and anon nothing, an unsent photo is Tara's alone; a player cannot sign one or several, list, read info, or read with no or a look-alike operation, Tara can sign and reads with none; the pros' board lists every audience but Unpaid and one player, newest first, in four columns, not a message sent while the clinic was a draft, not a juniors clinic's (decision 0061) nor its photo, and a pro downloads its photos, not an Unpaid or unsent one, and cannot sign; a player and Tara cannot call it, anon cannot run it; the board shows `photo_paths` last with select-only grants; the helper's grants; exactly two policies across `storage.objects` and `storage.buckets`, whatever their name; only photos of a clinic ended 90 days and a minute ago expire, not a minute short, for the service role alone; a canceled registration loses an everyone photo. 72 checks; red first against each earlier round's schema on the rows it added (21, then 2), and under single-rule breaks each on its predicted rows |
| `message_everyone` | `20261130000006` from the rule, on seven made accounts (a member, a non-member, a pro with no player, a member with a non-member child, a non-member with an archived member child, an archived-only account, a deleted one): each audience tells exactly the right ones, once, never the sender or the deleted; the count shown equals the number told; members, non-members and the no-player accounts add up to everyone; every row meets `notification_targets` check 5; a bad audience, an empty or 2001-character body, a member and a pro are refused with nothing written; anon has no EXECUTE and no client reaches the rule. Red first (no function), then under 16 single-rule mutants |
| `private_clinics` | `20261130000003` (decision 0062, Tara 2026-11-23: "private events/clinics and allow me to privately invite people"): a new clinic is not private; the switch sets the column and `clinics_admin` shows it; switching on or off tells nobody; a member not on it is not listed it, and Register and a late request are refused with `clinic_not_found` (the unpublished clinic's words) leaving no row and no notice; Tara's invite, add and guest work, the invitation is sent, the invited player is then listed it and can Accept; a player on it registering again adds nothing (`already_registered`); a pro sees it in the week; her message reaches only who is on it; a player who cancels drops off the list and cannot register again; a player cannot switch it (state unchanged), anon and PUBLIC cannot call it; an unknown clinic is `clinic_not_found`; copy week keeps it private; off again it is listed to everyone and a member registers (Waitlist); a canceled private clinic shows only to who was on it. Red first: `column "is_private" does not exist`; the view's condition, each guard and the copy's flag removed one at a time turned their own rows red. 31 checks |
| `canceled_drafts` | 20260929000001: a clinic a player never saw published never appears to them, canceled or not; a published clinic that is canceled still shows Canceled; publishing stamps `published_at` and a cancel keeps it; every published row carries a stamp; a member cannot write it (asserted on the row, not the error); since `20260929000002` a player placed in a draft that is canceled is not told and does not find it in Past, while a published clinic that is canceled still notifies and stays in Past. Red first: under the old view `canceled_draft_invisible_to_player` read 1; before 000002 the notification and Past rows read 1. 12 checks |
| `clinics_by_gender` | 20261030000001 (decision 0044): a man sees Men and Coed and cannot register or ask late for Ladies; a woman the same way round; an unanswered player sees and registers for everything; Tara's `clinics_admin` lists all and she places anyone anywhere, and a clinic someone was placed in stays in their list; a player answers once, only for their own player, and cannot change it (RPC, column, or a new row born answered); Tara sets and clears it; anon holds nothing. Red first, one break at a time (decision 0044, Checked). 25 checks |
| `one_account_many_players` | 20261115000001 (decision 0057, juniors phase 0): with a child (Sam) on Maria's account, a second adult is refused (one per account); as Maria, `players` returns her adult row alone, `my_registrations` and `my_past_clinics` show none of Sam's spots, her own still shows; Tara reads both rows; a mother of a son sees no Men's clinic, nor with the child's answer cleared; a child is refused an adult clinic and an adult a juniors clinic (`wrong_player_kind`, registrations and late requests), Tara may place anyone; the calendar feed names the child's clinics; a parent with a child can delete the account and the child is anonymised and inactive; an active child still needs a birthday; `guard_player_kind` not callable. Red before the migration on every check but the two "still works" ones |
| `juniors_family` | 20261118000001 (decision 0061, juniors phase 1): signed out, nothing; Maria adds three children (account becomes `both`), the same child twice, a blank name and a missing or future birthday are refused, a parent-only account stays `parent`; `my_children` lists her children with ages derived from the birthday; she edits a child but never her adult row through it; Ken (another member) and Casey (a pro) see, edit, remove and sign for none of them; a child with an upcoming spot is not removed, an archived child leaves the list and cannot be edited; with no junior text every child is `not_available` and nothing can be signed; once published, `needed`, a stale or adult version and a one-word name are refused, signing records signer, child, version and account email, twice keeps the first, the sibling still needs their own, next year's version needs a new signature, the adult waiver is untouched and its function refuses the junior version, an acceptance on adult text and a hard delete of a signed child fail on their foreign keys; her five programs in her order with her age guidance, the two Elites need approval, only Tara edits (members and pros `not_authorized`), names unique and required, parents see active programs only; requests are one per child and program, Red Dot needs none, an adult row, an archived child or program and another parent are refused, Tara's list names child, parent and program (members and pros refused), she approves once, declines, preapproves (also after a decline), a declined child is not re-asked; no client reads the three tables; the phase 0 rule still holds as the client role. 87 checks (seven of them the state after a refusal, added in review); red before the migration (the probe stops at the first missing function), and 12 single-rule mutations each went red |
| `juniors_review` | 20261118000002 (decision 0061, Review: the sql-auditor's findings on 20261118000001). A child holds no spot, late request or accepted invitation without a signature on the current junior waiver (`junior_waiver_required`), or while none is published (`junior_waiver_not_available`), each with no row left behind; declining needs none; a signed child registers, asks late and accepts an invitation without the parent's adult waiver while the adult still needs her own; Tara may place an unsigned child; a child in an adult clinic hears `wrong_player_kind` before any waiver; an archived child registers, asks late and accepts nothing (`player_not_found`, rows unchanged) and a pending late request keeps a child from removal; a child Tara decided for, or one signed for, is `child_locked` (unchanged), a pending request alone is not; the signature keeps the child's name and birthday through the account being blanked; old apps' `my_news` ignores an archived child and `my_clinic_messages` shows the adult's clinics only; `set_my_gender` and `request_level_approval` refuse a child; the adult waiver functions never name junior text; a child signature row is the child's own parent's on an active child and is never edited (`guard_junior_waiver_acceptance`); ten children, not eleven; an adult Tara deactivated still registers, asks late and accepts (second pass). 53 checks (54 since `h1n`, 20261210000002): 39 of the first 50 red before the fix migration, and the three adult rows red before the second pass (the 11 green are the "still works" rows and states that already held, such as no level row when the old function said `approval_not_needed`); 27 single-rule mutations each red, except two layers that stay green alone because the other holds (`current_waiver`'s kind filter, `accept_child_waiver`'s owner check against the trigger). `pro_role` r10: a pro sees a juniors clinic in `pro_today`, `pro_week` and `clinic_round_people`, not its children, gets no seated child from `clinic_rounds`, and cannot seat, court or mark a child (`not_in_clinic`, `not_this_week`, `not_today`), the child staying where Tara put them; Tara still sees the child |
| `tara_fixes_a_child` | 20261228000013. A signed child's parent is refused and Tara is not; a parent cannot call hers on their own child; the signature still says what was signed; no birthday past 100 years back or in the future, for adding, editing and hers, and 100 years to the day is allowed;  a pro is refused; it works after she decided a program too; never an adult, a removed child, a blank name or a second copy of one child. |
| `junior_sessions` | 20261203000002 (decision 0063): a draft is nobody's; a parent sees the session for their own child at the family's member or non-member price and opening; the windows, the junior waiver (and none published), a saved and not declined card, own active child and signed out, each refused with no row; full is `session_full` and writes nothing, the same child twice is one row; Junior Elite needs approval (a request is not one); a drop-in-only session refuses sign-up; days off leave the dates and are archived when taken back; Tara's session edit keeps every snapshot, her own price wins and is marked; she adds past the cap and removes (row kept); Can't Attend once, on a class date, own sign-up only; the family's membership moves the unpaid sign-up and a child cannot diverge from it; a canceled session's sign-ups are canceled; parents see no other child, no count column, none of Tara's functions. 70 checks |
| `junior_dropins` | 20261203000002 (decision 0063): drop-ins on a full session and a drop-in-only one at the family's drop-in price, all dates or none, a second tap changes nothing; card, waiver and own child; members and non-members ask any time once published (Tara, 20261203000004); no program approval asked; a signed-up child does not drop in; Tara decides each date once, an approval tells the parent in her words and a decline tells no one, a declined date is not asked again; requests are counted apart from the cap and Tara approves past it; the parent cancels before class, not after, and nothing after start; no-show from class start, Tara's only; no day off or session edit strands a live drop-in; a child with one to come is not removed. 51 checks |
| `junior_dropins_follow_approval` | 20261213000001 (decision 0070), from Tara's 2026-12-13 rule and the reviews' fixes: in a program that needs no approval an open date is approved when asked, decided by nobody, Tara told nothing and the parent told once in her approval words; a full date is requested, Tara's words name it and the parent gets no approval words; one call with a full and an open date answers one of each and names only the full one; a program that needs approval keeps every date requested, a child she approved included; the space per date, one date per rule (a canceled sign-up, a Can't Attend, a canceled sign-up's Can't Attend, a Can't Attend whose child came as a linked walk-in, approved, requested, canceled and declined drop-ins, unlinked, removed and linked walk-ins); a second child of one account on a class the first holds asks Tara (no cap read off the answers); before the family's opening every date asks, a drop-in-only session has no window; a second tap on a waiting date after a place opens changes nothing; and a date approved this way charged by Tara's tap as a pending `dropin_fee`. Each rule broken once and its rows went red. 33 checks |
| `junior_dropins_by_week` | 20261226000001 (decision 0071), from Tara's 2026-12-26 words, each moment a literal read off a 2027 calendar and the real functions run at it: a member is refused at Thursday 7:59:59 and in at 8:00, a non-member refused at Friday 11:59:59 and in at noon; only the following week, and one closed date refuses the whole call with nothing written; a Saturday 9 PM class and a Sunday one belong to their own weeks; the week the clocks change; a parent is offered only open dates and the session still shows with none; a signed-up child keeps every date, a canceled sign-up does not; without the switch any date, any time; only Tara sets it, by the save or the table; a save that leaves it out keeps it, and there is one version of the save; Elite still waits for her. `dropins_open_later` (decision 0072) is true only while the coming dates are all closed to this family, false once one opens, with none left, for a signed-up child and with the switch off. Each rule broken once and its rows went red. 57 checks |
| `tara_answers_1226` | Decision 0072, points 6 to 8: a late request on a full clinic is refused with the count and moves nobody, her yes puts the player in with one notice, a call without the yes stays refused, only Tara, never into a canceled or finished clinic, and a player's own ask carries no count; a deletion tells her once per upcoming spot and approved drop-in as "Deleted Player", not for a played clinic, one she canceled, a date still waiting, or a second deletion; a parent's cancel of an approved drop-in tells her, a waiting one and her own cancel do not; the canceled and spot-opened notices give the day and time in New York (Saturday 9:30 PM is Sunday in UTC). 42 checks |
| `signup_then_tara_decides` | 20261226000002 (decision 0073), from Tara's words of 2026-12-27: a child not approved waits at the family's price, one approved before is in, every other refusal still refuses and writes nothing; a waiting child holds no place and is in no count, roster, pro's week, message, charge or report; one answer each, a no stands for the parent, a full session never stops her yes; each notice word for word, never "waitlist", under the shared cap of 10; what the shipped apps are told; a canceled session, a deleted account and a removed child; a request never in is never on the roster as canceled; her newest word wins between a no and a program approval; her Add replaces her no; nothing is answered after the last class; who may call the functions. 78 separate breaks, each seen red |
| `junior_money` | 20261203000002 (decision 0063): nothing charges by itself; Tara's tap writes one pending `session_fee` at her price on the booking account, no registration; a second tap and a second live row refused; a live success marks paid, `admin_refund_payment` and a dashboard refund find the sign-up, a full refund unmarks it, test mode does neither; a failed charge shows failed and is charged again once; Tara's price is fixed once a fee is on its way; drop-ins after class, approved only, no-show billed; one parent per row and the kind matches; a canceled session and a deleted account cancel unsent fees; the money reports still run and clinic fees are untouched; only Tara, only while payments are on. 42 checks |
| `junior_tara_answers_1201` | 20261203000004 (decision 0063, Tara's answers): the approved drop-in's words, with "today" or the class's weekday and date and its start time (4pm, 4:30pm, 12am), not callable by any client; the board report counts a session fee once collected and owed once the session has begun, dated by its first class, drop-in fees and test mode left out, a canceled sign-up owing nothing, the attendance counts unchanged. 9 checks |
| `junior_waiver_text` | 20261203000005 (decision 0061): Tara's junior waiver of 2026-12-02, a `waivers` row of kind junior with her title, organizer and text character for character (md5), the coverage period gone, her two curly apostrophes kept. The seed removes `junior_waiver_version` locally so the juniors probes start from no text; on hosted the migration makes it current. 6 checks |
| `junior_elite_days` | 20261203000002 (decision 0063): an Elite day takes the adult windows (Thursday 08:00, Friday noon New York); only a juniors clinic carries a program; an unapproved child is refused by Register and a late request (a request is not approval), Tara places anyone; a member family's child is in during the members' window, a non-member's waits for Friday noon, then the Waitlist, and full is the Waitlist; the family's membership sets and follows the price, an inactive adult is no member family; the old apps' `clinics_public` and `my_registrations` show nothing new; the new read shows the child's own price, opening and status to the parent only; an adult registers as before. 30 checks |
| `elite_copy_week` | 20261209000001 (launch checklist J8): Copy to next week keeps a juniors clinic tied to its program and keeps its two prices, rain off; an adult copy and a juniors clinic with no program are unchanged (no program, prices from the length); the parent sees the copied Elite day at the member price once Tara publishes it; a private Elite day is listed only to a child Tara put on it; changing an Elite day's length keeps Tara's prices while an adult clinic's takes the table's. 20 checks |
| `junior_grants` | 20261203000002 and 20261203000003 (decision 0063): no client privilege on the five new tables, RLS on; anon and PUBLIC execute none of the 47 functions; authenticated executes exactly the client ones; every definer pins `search_path`; the new payments and clinics columns are not client-readable. Asserted with `has_*_privilege`, never by calling |
| `junior_review` | 20261203000003 (decision 0063, Review): held, declined and disputed junior fees and held refunds listed for Tara with their ids, a fee refunded in full reads refunded, one row per booking and none once it no longer owes; an ended session and a played drop-in keep their price on a membership change; a sign-up (parent or Tara) cancels the child's drop-ins to come; a canceled session closes every open request; a child moved to another family takes its membership and is billed to it; an archived program is not bookable. 27 checks; 16 of the first 19 red on 20261203000002, 6 of the second pass's 8 red on the first version of the fix |
| `junior_ages` | 20261207000001 (decision 0065): the reader of her ages text (8 literal cases) and the age on a given New York day, who sees which program, session and juniors clinic at the edges (the day before and on the 7th and 10th birthdays), a parent refused on all four paths with no row written, Tara's check then her Add, and a program the child holds staying listed. her approval standing over the ages, her place_player and invitation (and the parent's Accept), and what keeps a program listed (g7: a live session, a drop-in to come, a placed clinic, an open request; not an ended session, a declined request or a clinic she removed them from). Birthdays on New York's date, lists compared in brackets. 53 checks, red before the migration; twelve single breaks, four from the build and eight from the sql-auditor's findings, each red on its predicted rows |
| `juniors_order_notes_ratings` | 20261207000002 (decision 0066): her programs listed in her order (Red, Orange, Rec, Junior Elite, Elite, camps; weekday Sunday first; then her number), with her live names and drifted numbers as the fixture; the parent's note with a request (the old two-argument call, a note added to a waiting request, none after her decision, too long refused, only Tara reads it, cleared when the account is deleted); a pro's today and week carry each adult's rating. 24 checks, red before the migration and on six single breaks |
| `copy_week` | Decision 0027 §2 on hand-worked times across the 2026-11-01 daylight-saving change: 9:00 AM Saturday Oct 31 EDT to 9:00 AM Saturday Nov 7 EST (13:00 to 14:00 UTC), a Tuesday evening, a Saturday 9 pm that is Sunday in UTC and still its New York week's; windows, close and prices from the rule and the length even when the source overrode them; the source untouched and nobody, no court, no message carried; drafts copied, canceled clinics and other weeks not; two same-name same-time clinics are two copies; a second call creates nothing, a canceled copy is made again; drafts invisible to a member in the target week and on a week two weeks from any run date; a Monday and null refused (`not_a_sunday`), a member refused and nothing created, anon and PUBLIC hold no EXECUTE. Every other clinic in the weeks it uses is set aside inside its transaction, so the counts hold on any run date. Red first under seven mutants (168 hours, the source's windows, no skip, published copies, canceled sources, the UTC week, no `require_admin`); since the sql-auditor, one name on two days and neighbours sharing only a name or only a time, red under a start-only key. 33 checks |
| `clinic_messaging` | Decision 0005: a targeted message is readable only by the group it went to; the whole list each player sees is asserted; the recipients table is hidden; each recipient notified once |
| `schema_decisions` | Tara's decisions with a DB consequence stay true |
| `notification_targets` | Every notification opens something (MVP audit item 12): `invite_from_pool` writes `registration` with the registration id, which the player resolves through `my_registrations` and nobody else can; Tara's accept and cancel rows name the registration and resolve through `registrations_admin` (never `my_registrations`, hence the app's second branch), a canceled one included; the seed's invitation is the producer's own and resolves for Maria; every row points at something its recipient may open; every `notify_account` caller names `clinic` or `registration` as a literal, and the nine known producers are found (`register_for_clinic` and `place_player` since 20260928000001; `cancel_invitation`, a tenth producer since 20260928500001, is covered by the enumerating checks but not named in that list). Red first under three mutants (the old hand-typed seed row, 2 checks; an invite that names the clinic, 3; a third entity type and a variable one, 2) |
| `waitlist_move_in` | Decision 0047: before the clinic's New York day, `invite_from_pool` puts a Waitlist player straight into You're In! with Tara's #1 and no invitation; on clinic day, or after it, it invites as before; 12:30 AM tomorrow counts as before clinic day; a draft moves in and tells nobody; a second tap is refused and sends nothing; a player cannot press it. 11:30 PM tonight is clinic day (a UTC-date rule goes red there); tomorrow inside the 3-hour cutoff invites. Red on 8 rows against the old function |
| `waitlist_position` | 20261204000002 (decision 0064): a player's own place on the Waitlist is 1 + the Waitlist entries that joined before them; a canceled entry does not count; when one ahead is moved in, everyone behind moves up; a canceled or Response Needed entry, or another clinic's Waitlist, does not count; two at the same moment are ordered by id; null off the Waitlist; the newest joiner's place is the length (pinned; Tara accepted it, question 188); someone Tara puts back through `place_player` keeps their first spot (question 189); still one's own row only; the view's columns exactly; anon still reads nothing. 16 checks |
| `level_approval` | Decision 0048: the level read from a clinic's name; a 2.5 refused Register and the late request at a 3.0 clinic and offered nothing else; at the level, or unrated, as before; asking records once and tells Tara once; Tara approves once and tells the player once; the approval lasts, covers lower levels and not higher; Remove refuses again but keeps the spot taken; Tara places anyone; the rating cannot be changed by its player, only by Tara; no second player row on the account. Red on 6 rows with the triggers disabled |
| `next_update_1107` | Tara's 11-06 list (20261107000002), from the rule: one player's message reaches only them (and shows on that clinic for them alone, not for the rest of it); a player in nothing can be messaged; empty refused; the group sender refuses `player`; players and pros cannot message. Invite anyone: Response Needed, source `invite`, her sentence; a full clinic still invites; never someone already In or waiting, never a draft, never by a player or a pro; a decline cancels (Tara reads "Rob Delgado declined Probe Next Week.") and asked again he accepts; a Waitlist decline still waits. The pros' week: today to six days out, You're In! only, `pro_today`'s exact columns; a court set and cleared; refused past the week, on a Waitlist row and court 0; players cannot read it or set courts. |
| `clinic_guests` | Decision 0052, from the rule: only Tara adds, lists, courts and removes a guest (a player and a pro are refused; nobody reads the table); both names needed, trimmed; never on a canceled clinic; a guest notifies nobody and is not a registration; a guest takes the spot (a member in the window waits, a late request is `clinic_full`), and once removed the row is kept and the spot is free again; `clinic_taken` is internal. |
| `clinic_price_and_rain` | Decision 0053, from the rule: a new rate reprices the unpaid, uncharged registrations (In, Waitlist, a no-show, a late cancel) and never the Paid or charged ones; the same rate again moves nothing; rain half halves those In who came and shows on `clinics_admin`, while a no-show and a late cancel pay in full; marked a no-show while raining goes back to full and unmarked is half again; added while raining owes half; a new rate while raining stays half ($23 to $11.50); off puts the full rate back; a zero rate is refused and moves nothing; a player and a pro are refused; the reprice is internal. |
| `tara_items_0054` | Decision 0054, from her words: a same-day decline is removed and not counted as her cancel, a decline days ahead still waits; invited while full accepts, invited with room is refused once a guest fills it and accepts once a spot opens, every path into Response Needed is stamped, Tara still adds past the cap; one player's price survives a rate change, the rain half and the rain trigger, is put back with null, and is refused on Paid, charged, a plain cancel, $0 and over $1,000, and to a player or a pro; rounds only on a 105, from You're In! and guests, one place per round, a pro reads the week's and (since decision 0056) writes them, a player reads nothing, someone who left is marked gone |
| `tara_answers_1209` | Decision 0069, from Tara's words: a session sign-up writes no charge (174); a member parent with no rating gets the member price for a child (181); a parent with no adult waiver signs a child up, while registering, a late request and accepting an invitation are each `waiver_required` with nothing written, declining needs none and lands on the Waitlist, and Tara, who signs none, still asks late and accepts for her own player (191, 20261210000002). 14 checks; each rule red when broken |
| `pros_juniors_week` | Decision 0068 (20261210000001), from Tara's spec 05 and the sql-auditor's review: a pro's `pro_junior_week` lists each session class today to six days out and never the seventh (an exact row count, since the harness passes any actual containing a lettered expected), every child with age, Session, Drop-In, Requested or Canceled, never a declined date, a request taken back unanswered, or a canceled drop-in once the child is back on that class; a Can't Attend as absent; the parent's name and phone; its column list pinned literally; no draft, canceled session, canceled sign-up or day off; a parent and Tara (no pro) are refused. `pro_set_junior_no_show` marks and sets back a session child on today's started class, keeping the row with the pro who set it; refuses another day, a day that is no class date of it, a pending drop-in even today, and a class not started; once one drop-in on a class is charged, the charged one, an uncharged one and a session child all answer `clinic_locked` and nothing moves. No client role reads or writes the table; the internal lock is nobody's to call. 39 checks; sixteen single-rule mutations each red |
| `junior_walkins` | 20261210000005, from Tara's spec 05 and question 194: a known child's walk-in is one approved drop-in at the family's drop-in price (member $20, not $25), never two on a second tap; a child signed up for the session gets none; a drop-in already asked for that day is approved, not doubled. A new child shows on the pro's class as a walk-in with the names and phone typed; the same name twice, no parent, no name, another day or a session with no class today are refused. Tara sees only the new child; her link makes it the child's drop-in once, never twice, and reuses a drop-in the child already has; her removal keeps the row and refuses a linked one. A pro finds a child by two letters or more, never reads her list or links; a parent can do neither; no price argument; no client reads the table; anon executes nothing. Since the sql-auditor (2026-12-10): a pro cannot overrule Tara's decline for that date or add a child outside the program's ages, two children with one name each get a walk-in, and a typed walk-in is not linked to a child already on the class. 35 checks; six single-rule mutations each red |
| `junior_fees_not_charged` | 20261228000008: a class day with fees Tara could charge and has not is one row, once it has ended; charged, declined, resolved, canceled, free and no-card bookings are not in it; only Tara reads it. Five breaks of the function each turn it red |
| `junior_one_class_one_fee` | 20261228000006: in a session with one class, a yes to a waiting sign-up (Tara's Approve or her Add) covers the child's drop-in for that class even once it has begun, and the pro's walk-in lets go of it, so one class owes one fee; a drop-in already charged or marked paid stays, and charging the sign-up is then refused (`already_charged`); in a longer session a drop-in already begun is still owed (question 178's default) and never stops the session fee. Neither junior charge is queued without the family's own saved card (`no_card_on_file`), as for an adult. 10 checks; nine single-rule mutations each red |
| `junior_notices` | 20261210000006, from the words John approved 2026-12-10 (question 186): a parent's own sign-up and Tara's add each send the parent "Quinn is in Notice Dot, Mondays at 4:00 PM, starting Jan 4.", a program named by its weekday says it once, Tara is not told, a deleted account is told nothing, a parent joining a session under way is told the next class, not a first one already past; the expected dates are built from arrays, never `to_char`. The decline's words are pinned in `junior_dropins` d6i. 6 checks; five single-rule mutations each red |
| `pro_rounds` | Decision 0056 (20261111000002), from Tara's words: a pro sets a court of a 105's round in the week and the rounds read it back to the pro and to Tara, a move is a move; a 105 eight days out, a draft and an id that is no clinic are each `not_this_week` with nothing written; a player is refused with nothing written; Tara still sets rounds, past the week too, and a non-105 is `not_105` for her and a pro; `clinic_round_people` lists You're In! and live guests by last name (not the Waitlist, not a removed guest) with the ids a court takes, to Tara and a pro in the week only, a player refused; names only; anon executes neither |
| `court_reservations` | Decision 0058 (20261211000005), written red first from the plan: the defaults; nothing for a member until `courts_live`, Tara either way; non-members refused with nothing written; no double booking, back to back fine; length, start minute, hours, the 7-day window and the 7:00 AM opening, the past; 1 a day and 2 upcoming, freed by a cancel; a member cancels only their own and only before it starts; a published clinic holds its counted-down courts plus every court anyone is on (You're In! rows and 105 rounds), a draft or canceled one nothing; blocks hold one court or all, list the bookings under them and cancel none, are archived on removal; `court_day` says taken or free and never who or why; `my_court_bookings` is the caller's and never carries Tara's note; nothing on a member's side answers while not live, except for a tester who is a member or an admin (books, reads, lists, cancels; a non-member tester, a non-tester and a removed tester refused; only Tara changes the list; `courts_available_for_me` true and false; deleting an account takes a tester off); the exclusion constraint alone (23P01); when a day opens, exact across both DST changes; Tara's side refuses a member and an inactive court; settings and hours validated; deleting an account cancels its upcoming bookings; anon calls nothing, RLS on, no client grant. 86 of the first 88 red before the migration, the 24 added after the sql-auditor red against the first version or a named mutation, the 29 tester rows red before the testers change or under a named mutation; each rule removed alone turns its rows red |
| `refund_then_charge_again` | 20261223000001, from decision 0018 section 1 and the audit of 2026-12-23: $22 paid, refunded, set to $28, charged $28 once; a refund alone or the same price owes nothing; no charge while the refund is on its way or only part went back; a second tap and a second live row are refused; a late repeat of an old event changes nothing; a refund that fails afterwards cancels the unsent new fee and holds one that may have been sent; refunding the first fee again leaves Paid on. The same for a session and a drop-in. Each rule broken alone turned it red (2026-12-23) |
| `canceled_session_families` | 20261223000002 and 20261223000007: canceling a juniors session tells each family still on it and every pro once, a draft nobody; a paid fee waits as `paid_canceled` until refunded; a paid or possibly charged child is not removed, an unsent fee goes with them, and a session's possibly charged fee is held, never sent again; `admin_cancel_dropin` both ways, refused to a parent, a pro and anyone signed out |
| `board_report_sessions` | 20261223000003: the board report's rows, sessions included, add up to its totals by hand arithmetic (due $347, collected $247), with a part refund, a lost dispute, a canceled session, a drop-in and test money |
| `late_request_card` | 20261223000004: a late request without a card, or with a declined one, is refused and writes nothing; 280 characters; no late request approved after the clinic; a drop-in still approved and charged after its class, with no notice; a request keeps a child only until the clinic ends |
| `cancel_after_start` | 20261223000005: a player's cancel stops at the start and Tara's does not; no answer to a player says the clinic was full |
| `deletion_words` | 20261223000006: what an account deletion blanks and what it keeps, another family untouched, and nobody deleted can be placed |
| `audit_fixes_1223` | 20261223000008 to 20261223000012: full-name search, who is a child in `pro_week`, the walk-in note, message and name limits, and your own court booking after you stop being a member |
| `membership_reprice` | 20261111000001: Tara changing a membership moves the player's registrations not yet charged to the new price (You're In!, Waitlist, a late cancel, the rain half), and leaves Paid, charged, a plain cancel and a canceled clinic alone; a typed price keeps its amount; both ways; a player is refused and the helper is internal |
| `move_in_cancel_race` | Tara's Move In racing her own cancel of the clinic: the player does not end in You're In! and no "You're all set" is written. Red with the clinic's FOR SHARE removed |
| `remove_child_race` | 20261118000002 (decision 0061): a parent's Remove and a booking for the same child from two sessions, each order: Register, Accept of Tara's invitation, and a late request. The child is read `FOR KEY SHARE`, removal takes `FOR UPDATE`, so whoever goes first wins and an archived child never holds a spot or a pending request. Asserted on the rows; red with `register_for_clinic`'s lock taken out (an archived child left in the Waitlist) |
| `membership_accept_race` | 20261118000002, second pass: Tara's membership switch (an update of the player, then `follow_membership` locking the member's clinics) racing the member's Accept (the clinic, then the player). Both land and nobody deadlocks. Red before, with the player read `FOR SHARE` (`deadlock detected`) |
| `child_lock_race` | 20261118000002, second pass: Tara approves or preapproves while the parent renames the child. The rename waits and is refused (`child_locked`), so the approval stays on the child Tara saw; a rename that goes first is decided as renamed. Red before Tara's two functions locked the child (both renames committed) |
| `junior_dropin_space_race` | 20261213000001 (decision 0070): two parents ask at once for the last place on one date of a cap-1 session in a program that needs no approval, the second only once the first is seen holding its transaction; the first is told approved and the second requested, the second waited, the rows agree, and Tara is told once. Then Tara's Approve of a waiting date and another parent asking for that last place at once: the parent is told requested. Red with the request's lock back to `FOR SHARE` (both parents approved, Tara told nothing) and with no session lock in `admin_decide_dropin` (the parent approved too) |
| `request_notify_race` | 20261211000004 (issue #203): two identical first taps at once, for a program approval and for a drop-in on the same new date; each admin is told once; then a parent at 9 notices asks for 5 new children at once and exactly 10 notices go out. Red with a check-before-insert in place of the insert's own answer (each admin told twice), and with the cap's advisory lock removed (14) |
| `signup_answer_race` | 20261226000002 (decision 0073): her yes then the parent's cancel, the cancel then her yes, two yeses, and a no then a yes, the second starting while the first holds its transaction; one ending and one notice each; Register tapped twice at once makes one row; and her yes against the session canceled and against the account deleted, both ways round, always ends canceled. Red with either update unconditional, with the session lock taken out of `junior_sign_up`, and with either clean-up skipping a status |
| `dropin_answer_race` | 20261228000002 (decision 0072): Tara's yes then the parent's cancel tells her once; the cancel then her yes tells her nothing and refuses her yes; the cancel twice tells her once. Seen failing with the row lock taken out |
| `junior_capacity_race` | 20261203000002 (decision 0063): 12 parents (24 once by hand) sign their child up for a cap-3 session at once; exactly 3 in, the rest `session_full` with no row. Red with the session lock removed (4 in) |
| `junior_delete_race` | 20261203000003, L1 (decision 0063): a parent's account deletion and Tara's membership switch on the same family at once both finish, the sign-up given back and the child no longer a member. A deadlock with the deletion trigger's lock removed |
| `released_app_calls` | Every call the released apps make (`tests/released-app-calls.txt`, read out of their tags by `scripts/app-calls.py`) still fits: the function is there, takes what they send, and has a default for what they leave out; the columns they name are there. Seen red on a new required argument, a renamed column and a closed function |
| `accept_full_race` | Two players accepting the last spot of a clinic at once: one ends In, the other stays invited, the clinic holds its capacity. Red with the old FOR SHARE (3 in a clinic of 2) |
| `notification_copy` | 20260928000001, Tara's words from her catalogue (`docs/notifications.md`): per event, exactly the rows written, as recipient, type, what the row points at and the body character for character, compared whole. #1 from registering and from Tara's placement (a Thursday 9:00 AM and a Friday 8:30 PM clinic, built from the New York wall clock; the Friday is Saturday in UTC), #5 from registering into the Pool, #3 and #13 on accept, #14 on decline, #6 on Tara's Pool removal, #15 with the late and note suffixes. Negatives: accept sends no #1, and no #3 once Tara canceled the clinic; decline and a withdrawn invitation no #5; Tara's placement into the Pool nothing; a player's own Pool cancel no #6; Tara's removal from You're In! nothing, nor a Pool removal from a draft or canceled clinic; an approved late request one row, while one approved on an earlier day does not silence #1; and no #1 for a draft, started or canceled clinic. The payments switch is set off inside it, so it does not depend on the card check. Red first on the 12 positive rows against the old functions, and under 15 mutants, one per rule |
| `after_the_fact` | 20260928300001 and 20260928400001: no Accept into a canceled or finished clinic, no Invite or late-request Approve into a canceled one, and each refusal moves nothing and tells nobody; Declines still work; sanity rows prove the same calls work on a live clinic (red on the six predicted rows against the old functions); since `20261125000002` the cancel closes a waiting request (`cancel_closed_the_waiting_request`), and cases 4 and 5 use one left waiting on a clinic canceled before it |
| `push_devices` | `register_device` / `unregister_device`, attacked: nobody but the owner sees a token, the account is never a parameter, re-registering is idempotent |
| `device_token_exclusive` | 20261221000001 from the rule: a token belongs to the account that registered it last. Maria registers two phones, Ken registers one of them: that token is Ken's alone and Maria's other phone is untouched; Ken re-registering is one row; Ken cannot remove Maria's other token by unregister, by registering his own, or through the table; the token moves back when Maria registers it again; the unique constraint on `apns_token` exists; anon cannot execute. Red on 7 of 14 rows against the old function, and on `unique_index_on_apns_token` alone against a delete-then-upsert without the constraint (which also left two rows when two accounts registered at once) |
| `push_delivery` | 20260923000001: the audit columns exist and `authenticated` holds nothing on them (Maria's own `select delivery_error` is refused) while the app's eight columns still read; the AFTER INSERT trigger exists and no client can execute its function; with no vault secrets (or only one) an insert succeeds and queues nothing, with both (and an unreachable URL) it queues exactly one request carrying the row id and the secret header; and when the vault read itself raises (the trigger function handed to `anon` inside the rolled-back transaction) the insert still succeeds |
| `resend_failed_pushes` | 20270101000001: rows that failed for a passing reason in the last hour are asked for again, and no others (delivered, read, no phone, dead token, wrong key, too old, too new, overtaken by a newer notice about the same registration); 200 a run, oldest first; nothing without the vault secrets; no client can run it or see the schedule |
| `message_templates` | 20260928900001 from the rule: only Tara lists, saves or removes a saved message; a member and every other non-admin role (read from `account_role`, so the pro too) is refused all three and changes nothing; no client role holds anything on the table, anon and PUBLIC execute none; the same text is one live row whatever whitespace is at its ends, a different case another; Remove keeps the row stamped, a second Remove answers false and keeps the first stamp, the same words again are a new row; 1 to 1000 characters (1000 accented kept, 1001 refused), empty, blank and null refused and nothing written; the table refuses a newline or untrimmed body and a second live copy; newest first. Red first under eleven mutants (decision 0030). 46 checks |
| `hard_rules` | Hard rules 3, 4 and 7, attacked: every late answer to a taken-back, accepted or canceled spot changes nothing; canceling a clinic, deactivating a player and deleting an account lose no row; editing, archiving or deleting a template leaves its published clinic alone. And a sweep of every function's text: which may delete from what, and any UPDATE of a status that does not name the old one |
| `template_archive` | Only Tara archives or restores; the stamp survives a repeat; archived rows show to her and to nobody else; a clinic can still be built from an archived template |
| `payments_foundation` | Nobody charges anyone while payments are off; a player cannot write the ledger or forge a card; a double tap is one fee, and a second fee of another kind on the same row is refused (it asserted the opposite until 2026-09-27); the ledger, not a checkbox, marks a registration paid |
| `payments_ledger` | The gate on the owner-run view: Tara sees the row with names on it, Maria sees nothing, nobody writes through it |
| `payment_disputes` | 20260928200001 from the rule: the eight dispute columns exist and no client can read or write them (Maria's own `select ... dispute_status` is refused), `service_role` can; `stripe_record_dispute` is `service_role` only and, driven event by event in delivery order, records (with what Stripe took), replays the same, ignores an older event, never reopens a lost dispute (late, same second or newer), takes a newer decision and a newer dispute after a won one, refuses to let a second dispute replace a lost one (`second_dispute`), finds a held fee with no PaymentIntent through the metadata and only such a fee, matches no refund row and no unknown PaymentIntent, refuses a missing amount; the fee, its Paid flag (set beforehand) and other rows never move; the table refuses a half-written dispute; `admin_money_disputes` is admin only, definer, pinned, lists only open disputes, soonest respond-by first, with the disputed amount, test mode until the switch to live; the ledger shows Tara the status. Red first on the old schema and under eleven mutants (a member column grant, no event-order guard, a reopenable decision, refund rows matched, decided disputes listed, no `require_admin`, test mode listed after the switch, a lost dispute clearing Paid, a second dispute replacing a lost one, the metadata taking a row with its own PaymentIntent, no metadata fallback). 28 checks |
| `stripe_live_cutover` | 20260927200001, the sandbox-to-live switch: a test-mode fee never marks paid and a test refund never unmarks Tara's own mark, while live and unrecorded rows behave as before; the board report and its clinic row count no test money (3600, not 5900); the ledger lists test rows until the switch and hides them after; `stripe_cutover_to_live` is refused while a live payment exists and on a second run, changing nothing, and otherwise clears every card, cancels what is waiting, marks old rows test, records the moment, and Maria is then asked for a real card; no client role may run it. Red first on the old board report, the old Paid trigger, an unfiltered view, a no-op cutover and an unguarded one | 31 |
| `card_payment_method` | 20261014000003: the card summary names its exact Stripe PaymentMethod (`accounts.card_payment_method_id`), and every path that clears the summary (a direct clear as the edge functions do it, `delete_my_account`, `stripe_cutover_to_live`) clears the id with it through the trigger `accounts_card_pm_follows_summary`; no client may write it |
| `golive_state` | After a reset the database is in the pre-live state whatever go-live migrations exist (no `stripe_live_since`, payments off, no switch-on moment): `supabase/seed.sql` undoes the cutover (`20261014000004`) and payments on (`20261014000005`) locally and in CI, since a migration replays on every reset (backlog, live review B3) |
| `money_reports` | The board report from the rule, on a hand-computed fixture: every column of both functions, the snapshot beats a later membership correction, a refund is subtracted, late-cancel and no-show fees are income, the New York date decides the month at both edges, the clinic rows add up to the totals, `invalid_period`, a member gets `not_authorized`, anon and PUBLIC hold no EXECUTE, and the ledger shows `failure_code` to Tara and nothing to Maria. Red first under two mutants (membership from `players.is_member`, 7 checks; refunds not subtracted, 4). Since 2026-09-27 also the Money tab on the same fixture (one failed fee added): charged equals the board's collected over all time, declined and not charged yet for ended, not canceled clinics (refunded in full is settled, a retry that went through is charged, a canceled clinic's fee counts as charged and owes nothing), the clinic rows newest first and adding up, the declined list naming the cardholder, a member refused all three, `money_rows` internal. Red first: the page's old arithmetic, 2 checks; future clinics counted as owing, 3. Since 2026-09-28 a clinic whose every fee is disputed (Aug 25: a lost one Stripe took 1800 for, a lost one on a fee already refunded that Stripe took nothing more for, a partial lost of 600, one won, one open that Stripe holds) adds 5800, not 8200, to collected and charged; red under the old functions and under three wrong rules (the disputed amount instead of what Stripe took, an open dispute's hold subtracted too, the board subtracting while the Money tab does not) |
| `cancellation_policy` | Decisions 0012/0013: card required to register, no-shows, the courtesy window switched off at 0 days (and proven reversible at 90), one tap per clinic after it ends, the note only Tara reads; and one fee per player per clinic (20260927100001): a no-show flip after a charge is refused, the same flip by any other path still yields one fee, refund-then-flip-then-tap works, put back in after a late cancel is one fee whether or not the late fee was already charged, a canceled clinic is never charged. Red first on the old functions, 9 checks | 40 |
| `back_to_back_105` | Decision 0015 §13, Tara's rule and her own Sunday example as literals (Friday 16:30): a non-member's second 105 the same day is refused until 48 hours before the earlier start, allowed inside 48 hours, on another day, for a non-105, after leaving the first; members and Tara unaffected; clock time across both daylight-saving weekends; the same New York day across UTC midnight; a canceled clinic frees the day; the earlier start decides in either order; the helpers are internal | 22 |
| `declined_card` | Decision 0024 from Tara's two answers (20260928700001): a charge going from in flight to failed with Stripe's code marks the account; the player cannot register or accept (the refusal carries the code, nothing moves) but can still decline; she reads her own decline and nobody else's, never "lost" or "stolen"; she cannot clear it (column grants) and neither can a definer path acting for her, directly or by writing a card date (the trigger backstop); Tara is exempt; a hold, a retry, an idempotency hold, Did not go through (and a failure arriving for it later), our own refusal, a failed refund, a decline for the card before the one on file, and test money after the switch block nobody, a sandbox decline before it does; the four orders of a success and a decline, attempted and answered, each come out by attempt; Went through on an older held charge keeps a newer decline; Resolved is Tara's, only on a failed unresolved charge, stamped with who, leaves her list and both Declined figures (`money_rows` says `resolved`), keeps the charge and its date, is never charged again by Charge clinic, is refused a second time, and does not unblock; a new decline after it is back; a new card clears it and she registers and accepts; a replayed failure does not re-block; a success attempted after the decline clears it; a removed card keeps it (Register asks for a card first, Accept stays refused); no block while cards are not required; the swap to live takes every decline. Red first twice: on the first version, six mutants each red on exactly their predicted rows, and the sql-auditor's review then added 14 checks, 10 red on that version and 4 red on one mutant each | 67 |
| `card_consent` | Decision 0015 §5 and §7: a Stripe customer without a saved card cannot register, is not "has card" on the roster, cannot be charged (all three passed before 20260926000001); the permission is recorded with the server's words, version and build, asked again when the words change, unreadable and unwritable by clients, kept through account deletion, not removable by a hard delete (RESTRICT), purged 90 days after it and not before; ticking twice records once | 25 |
| `waiver` | Decision 0013 §4: her text is served, an unsigned account cannot register, a signature needs a full legal name and the current version, the email comes from the account, signing twice keeps the first record, Tara can place an unsigned player and see who has not signed, no client touches the tables; a hard delete of a signer fails and keeps both (RESTRICT, 20260927200002; red on CASCADE) while someone who never signed can still be removed | 27 |
| `account_deletion` | Decision 0013 §5: the person is scrubbed, registrations, ledger and Tara's note stay, a spot in a future clinic is given back, a played clinic keeps its row and its revenue, Tara cannot delete herself, a deleted row is never an admin | 18 |
| `late_cancellation` | Decision 0010 driven from the roles the app uses: a late You're In! cancel needs a note, pool drop-outs and Tara's removals are never late, the note reaches her roster; since 20260927100002 Tara's late cancel (late, by her, note trimmed, charged as a late cancel after the clinic; refused before the cutoff, twice, on a Pool entry, by a member) while her plain Remove records no fee, and who was told per registration as account:type (a player's own cancel tells every admin; Tara's Remove and her late cancel tell nobody). Red first: the old fan-out, 1 check; late cancel as the old Remove, 8 |
| `review_responses` | Only Tara mints a review link and the token is long and URL-safe; anon and authenticated hold no verb on either table; the edge function's role does; a repeat save on one (link, page version) is one row with a later `updated_at`; Tara reads every response back with its label, newest first; revoking a link keeps its responses |
| `calendar_feed` | Decision 0029 from the rule: no client privilege on `calendar_feeds` (Maria cannot read even her own row, Rob cannot read hers), the account is never a parameter, the same token twice and a new one after a reset that kills the old, Rob's reset leaves Maria alone; Maria's feed exactly (the 30-day edge kept, one second past it gone, Pool, a spot given up, a canceled and a draft clinic and Rob's clinic absent), then after her cancel, her Accept and Tara's cancel through the real RPCs; five output columns only; a deleted account gets no token and its link dies (by `delete_my_account`, and even with a row planted after deletion); a hard delete cascades; the token shape is a check constraint; who executes what. Red under 16 mutants, one per rule; exact comparison only (the substring rule let a longer list pass in its first draft) | 40 |
| `app_diagnostics` | Decision 0035 from the rule: Maria's 19 reports land under her account with one already in the window (a 23-hour-old row counts, a 25-hour-old one does not), the 21st is `too_many_reports` and does not land, Ken is unaffected; 65536 bytes of payload lands and 65537 is refused, in ASCII and in 'é' (bytes, not characters), by the RPC and by the table's own check; an invalid kind, a signed-out caller and a deleted account (`account_not_found`, nothing lands) are refused; the purge with rows a minute either side of 24 hours and a day either side of 90 days, then again doing nothing; `delete_my_account` and a bare `deleted_at` both unlink at once and keep the rows; Maria can neither read, write nor change the table nor call the admin read, and neither can the pro; no client privilege on the table by enumeration, column-level included; anon executes neither function and no client the purge; the account is not a parameter; Tara reads all 24 newest first, the limit is honoured and capped at 500, and the result has no account, name or email column; the foreign key is `on delete set null`; DELETE and TRUNCATE attacks last, and no row goes. Red under 16 mutants, one per rule (2026-10-01) | 46 |
| `app_diagnostics_race.sh` | Two concurrent `report_app_diagnostic` calls by Maria at 19 reports, the first held open three seconds: exactly 20 rows (the per-account advisory lock; red without it, 21, 2026-10-01) |
| `app_versions` | 20261130000005 from the rule: `min_app_version` is 1.0.0 and a member reads it; Maria's first report adds one row, her second changes it (version, build, `seen_at`) and adds none; 16 junk versions (empty, spaces, `-beta`, `v`, `1..0`, five parts, Arabic digits, leading zeros, 21 characters) and null, and 7 junk builds refused and nothing changed; 20 characters and four parts land; the table's own checks refuse a bad version and build; Maria can neither read the table nor insert, update or delete Ken's or Rob's row (state asserted); no uid and a deleted account are refused and land nothing; a null build lands; Tara reads `1.0.10:1,1.0.6:2,1.0.3:1` (by number, a deleted account's row left out), a member and the pro are refused; `delete_my_account` removes the row and no other; no client privilege on the table by enumeration, RLS on, no policy; anon executes neither function, nor reads `app_settings`; the account is not a parameter; both definer with a pinned `search_path`; the admin result is version and count; the foreign key cascades. Red against the old schema, then under 18 single-rule mutants (2026-11-30) | 65 |
| `app_versions_race.sh` | A report and an account deletion (`deleted_at`), each held open three seconds while the other starts, in both orders, with throwaway accounts: no row for the deleted account either way (the report's `FOR SHARE` on the account; red without it, one row in each order, 2026-11-30) |
| `clinic_photo_send_race.sh` | 20261202000001: two sends attaching one photo, the first held open three seconds, leave exactly one message carrying it (the advisory lock; red without it, two); a send naming a photo Tara's delete is removing waits and gets `photo_not_found`, no message (`for key share` on the object; red without it, one message naming a deleted photo) |
| `message_everyone_race.sh` | Message everyone and an account deletion (`delete_my_account`), each held open three seconds while the other starts, in both orders, with throwaway accounts: no notification left on the deleted account either way (the send's `FOR SHARE` on each account it tells). Red in both orders without the lock |
| `junior_session_message_race.sh` | Message the group (20261211000003) and an account deletion, each held open three seconds while the other starts, in both orders, with a throwaway pro on a throwaway session: no notification on the deleted account. Red in order 1 with the `deleted_at` re-check taken out of the locking query (the sql-auditor, 2026-12-11). |
| `capacity_race.sh` | Two racing registrations; invite-vs-accept; since 2026-09-28 every racer's notification matches the status they ended with (#1 in, #5 pooled; red on the old `register_for_clinic`, which wrote none) |
| `rush_via_api.sh` | The Thursday 8:00 rush the way phones make it: 200 signed-in members call `register_for_clinic` through PostgREST at once against a clinic of 8; every answer 200, exactly 8 in, 192 pooled, one row and one notification each, and the slowest answer printed (2026-10-01: 0.52 s; red with the row lock removed, 10 in) |
| `grants_baseline.sh` | Every privilege a client role holds equals `tests/grants-baseline.txt`, so a new grant is a line in the pull request; `scripts/check-hosted-grants.sh` compares production with the same file |
| `supabase_lints.sh` | Supabase's own database linter (splinter, vendored in `tests/vendor/splinter.sql`): every security finding is in `tests/supabase-lints-accepted.txt` with its reason, and every line there is still found. First it plants a function a signed-out visitor could run and has to catch it. `--hosted` runs it on production, read-only |
| `court_booking_race.sh` | Decision 0058 through PostgREST: 50 members book one court and time at once (exactly 1 booking, 49 `court_taken`, no 5xx), then one member books five courts at the same time (exactly 1, the rest `day_limit` or `court_taken`). Red with the advisory lock removed (5 bookings for one member in a day), and with the lock and the exclusion constraint removed (2 on one slot) |
| `place_player_race.sh` | 20260928000001's two locks in `place_player`, raced with held transactions: a double tap on Put in clinic sends one #1 (red without the clinic `FOR UPDATE`: two), and Tara's placement while the player's Accept is in flight sends none on top of #3 (red without the registration `FOR UPDATE`: #3 and #1) |
| `private_register_race.sh` | `20261130000003`: Tara's removal of a player from a private clinic held open while the player registers again; the player's call reads them still on it, gets `already_registered`, and no live row is left (the "on it, so let them through" guard would wait on `registrations_one_live` and then put them back) |
| `late_request_cancel_race.sh` | `20261125000002`'s clinic lock in `request_late_spot`, raced: Rob's late request held open, Tara's `cancel_clinic` a second later waits for it, then tells him and closes it; and the other way round, his request waits for her cancel and is refused, leaving none (red without the lock: `requests=pending`, no notice) |
| `accept_cancel_race.sh` | 20260928300001's clinic lock in `respond_to_invitation`, raced: Tara's `cancel_clinic` held open, Rob's Accept a second later waits and is refused, stays Response Needed, no acceptance written (red with the lock removed and with `FOR KEY SHARE`: Rob in, two acceptances) |
| `charge_player_race.sh` | Decision 0037's two locks in `admin_charge_player`, raced in three ways: Tara's Remove held open while a Charge tap lands (the player ends canceled, no payment), a No-show flip held open (the one payment is the no_show fee), a clinic cancel held open (no payment). Red with the registration lock removed (Casey charged, Ken charged clinic_fee) and with the clinic lock removed (Maria charged on a canceled clinic) |
| `back_to_back_105_race.sh` | Two concurrent registrations by one non-member for two same-day 105s: exactly one survives (the per-player lock in `register_for_clinic`; red without it, 2026-09-26) |
| `calendar_feed_race.sh` | Two first calls of `my_calendar_feed_token` at once (one held open three seconds) get the same token and leave one row (red without the re-read after the insert, and with a plain INSERT, 2026-09-28) |
| `refund_price_race.sh` | 20261223000001, each way round: Tara's new price and her Charge on a refunded fee, and a refund that fails against stripe-charge's claim of the new fee. One fee stands after each, and a fee that could still be stopped is not sent. Red without the price change's locks, without the trigger, and with a trigger that ignores the claim (2026-12-23) |
| `deletion_backfill.sh` | The last statement of 20261223000006, read out of the migration and run over a member deleted earlier: their words go, their waiting late request closes, nobody is told, another member is untouched (red with either half removed, 2026-12-23) |
| `junior_one_class_fee_race.sh` | A child's sign-up and drop-in for the only class of a session, charged at the same instant from two tabs: exactly one live fee (the session lock in both charge functions) |
| `one_fee_race.sh` | Two concurrent charges of different kinds for one player in one clinic (the unique index cannot see them): exactly one live fee survives (the per player-and-clinic lock in `admin_charge_registration`, 20260927100001; red without it, 2026-09-27: both went through) |
| `copy_week_race.sh` | Two simultaneous Copy to next week calls for one week (`admin_copy_week`, 20260928800002): the first holds its transaction open, the second waits on the advisory lock, then creates nothing; one draft per clinic (red without the lock, 2026-09-28: six drafts of a three-clinic week, one clinic copied twice) |
| `message_template_race.sh` | Two saves of one text at the same moment (decision 0030), the first held open: one live row and both get its id. Red with a check-then-insert and no unique index (two rows) and with the index but no ON CONFLICT (a unique violation), 2026-09-28 |
| `declined_card_race.sh` | 20260928700001: a later-attempted success held open while an earlier attempt's decline is recorded; the account ends with no decline, because `payments_card_decline` locks the account row before deciding (red without the lock, 2026-09-28) |
| `dispute_race.sh` | Two concurrent deliveries of one dispute (`stripe_record_dispute`, 20260928200001), each holding the row in turn: the newer event's state survives in either commit order. Both statuses are open on purpose, so only the order guard decides; red under a read-then-write version (round 1 ended at the older event), 2026-09-28 |
| `public_open_backfill.sh` | 20261101000001's backfill (decision 0046), run for real: three planted clinics, the migration file applied over them in one rolled-back transaction. A future week on the old Friday 08:00 moves to noon with its member open unchanged; a hand-set time and a week already open stay (each guard shown red by a copy of the migration without it, 2026-11-01) |
| `beginner_backfill.sh` | 20261106000001's rewrite of existing clinics (decision 0049), run for real: two planted clinics carrying the old value, the migration file applied over them in one rolled-back transaction; the beginner row loses its minimum, the 3.0+ row keeps it, and neither row's published date or price moves |
| `device_token_dedupe.sh` | 20261221000001's cleanup of tokens already stored on more than one account, run for real: the constraint dropped, five rows planted, the migration file applied over them in one rolled-back transaction; the newest row per token survives, a tie goes to the higher account id, a single token is untouched, three rows remain. Red with the cleanup's `>` flipped to `<` (the newest and tie rows keep the wrong account) |

**Swift**: 671 unit tests (`FXETennisTests`: price formatting, per-viewer
pricing, NTRP buckets, service-week edges, the cancel-cutoff policy with the hours as a parameter, 3 since decision 0013, the charge summary since 0016; since 2026-09-27 the request-failure classifier, a failed load keeping who you are, the waiver and card refusals reopening their steps, the 30-second reload throttle, the redraw moments, and the type scale under Larger Text; since 2026-09-28 the invitation push's Accept and Decline, the Remind me reminder, the calendar entry, and the haptics and chip motion; a clinic the player holds beyond the list's five-week edge staying on their screens, the instant-open snapshot's per-person and ended-clinic rules, Siri's next-clinic answer, and the Waitlist's history line; since 2026-11-18 juniors (`JuniorsTests`: the rows decoded as the migration returns them, a child's per-program approval state, every refusal's own line, birthdays that never move a day); since 2026-12-02 juniors sessions for parents (`JuniorSessionsTests`: both RPCs' rows with nulls and absent fields, the one action a session shows at hand-pinned moments, drop-in and Can't Attend dates, the family's bookings, the site's words on a phone outside New York, every refusal's line, Tara's juniors card sentence); since 2026-12-23 Tara's bounded reads, eight days back and past 1,000 rows, against a stubbed server (`AdminReadsTests`); since 2026-12-26 her juniors on the phone (`AdminJuniorsTests`)) and 50
XCUITests: 9 player flows
(`PlayerFlowUITests`: sign in / browse / register, undo, sign-up end to end,
the bell, profile edit, My Clinics, prices, hidden information, a declined card
saying why on Profile and holding no spot, skipped without the local service key) and 9 admin
flows (`AdminFlowUITests`: court / reminder / paid, Pool → invite → Accept,
directory note, cancel clinic, remove a player, remove from the Pool, Charge on
each row and Remove after a clinic (decision 0037), a player's note reaching
Tara (0039), Waive and Undo on a late cancel (0040)), Apple's
accessibility audit (`AccessibilityAuditUITests`, 5: the player's, Tara's and
the pro's screens, the status bar, the Return key) and 3 pro flows
(`ProFlowUITests`: the pro's Manage tab and a No-show; only a pro has it; today's
row at the XXXL text size keeps the name readable, the controls under it) and 2 juniors flows
(`JuniorsFlowUITests`, decision 0061: Add a Child, sign the waiver for them on a local
fixture text, no program asking for approval first (decision 0073); and with no text published, the page says
so and Remove child archives them), and 5 juniors session flows (`JuniorSessionsUITests`,
decision 0063: Register for Session showing the price and never the cap, drop-ins asked
on Junior Elite with Tara's confirm line, approved and canceled, a Red Dot Drop In
approved at once with no confirm line (decision 0070), Can't Attend, and no card opening the card step with Tara's junior
sentence). Four of the six files wait through `appears(within:)` (`Waiting.swift`), which looks at
once where Apple's looks after a second. The UI tests run against the
local stack and are order-dependent on a fresh seed. In CI they run against
the `fxe-ci` Supabase project (`scripts/ci-ui-tests.sh`, `docs/launch-checklist.md`
§F); on a Mac, through `scripts/run-ui-tests.sh`. Every pull request runs iOS 27; iOS 26 runs every night and on version tags
(`ios-26.yml`, since 2026-12-27; 18 until 2026-12-12 and 17 until 2026-10-30),
and the `ui-test-record` job fails a PR whose code has no green record.

**Web admin**: 348 Playwright tests (`web/tests/*.spec.mjs`) walk Tara's
side against a fresh seed: sign-in and the non-admin door, prices, walk-up,
courts, unpaid reminder, a note round-trip, cancel clinic, template archive
and restore, Money counts, the card-payments ledger, payments off, the
Payouts card (not connected, then Stripe's numbers, in a New York browser) and
an open dispute beside a declined card in Action Needed, and Resolved clearing a declined card from Action Needed while the card list keeps it, and the Pro box
round-tripping through a reload while a pro is turned away at the door
(`admin.spec.mjs`); a saved message kept, read back after a reload, chosen into the box and removed (archived), and the empty list (`saved-messages.spec.mjs`); every script served from the site itself and the
rate-limit line (`pages.spec.mjs`); the service week at hand-worked instants in
three laptop time zones, the This week split, a read past a 1000-row cap, and
a past clinic kept off the tab until Show earlier (`week.spec.mjs`); Copy to
next week making drafts once and then nothing, the court sheet by court with
No court yet last and a member reading nothing there, and the history line on
a Pool row and the Players tab (`tools.spec.mjs`); the Courts tab (`courts.spec.mjs`):
the day with a seed clinic holding its courts, a booking for a member with her
note then canceled, a block listing the booking under it and canceling nobody,
a clinic published over a booking warned, and the court rules with the members switch
locked (words, not a control) refusing a bad value then saving, and a TestFlight tester added,
listed and taken off (kept as removed); and the members' site
(`play.spec.mjs`, since 2026-10-25): a fresh browser signed out with only
this site's scripts, its own sign-in apart from the admin's, Register with a
note, the Waitlist when full, Accept and Decline, the 3-hour late cancel
with its note, Message Tara after the close, the member-only window, nothing
hidden on any page, the bell, Edit details, sign-up through the waiver, and
no sideways scroll at phone width; and juniors phase 1 on both sites
(`juniors.spec.mjs`, decision 0061): a parent adds a child and edits the
name, a future birthday and the same child twice refused with nothing saved,
the junior waiver signed for one child and the name then locked, Remove
behind its confirmation archiving the row, another member finding nothing on
a child's page, Request Approval reaching Tara's Action Needed and coming
back Approved, a decline and her later Approve, a preapproval, a program's
description reaching a parent, a new program's name rules with Archive and
Restore, and a child under the parent on Players with none of an adult's
controls; and juniors phase 2 on the laptop (`juniors-sessions.spec.mjs`,
decision 0063): a session made in the dialog with its refusals, published,
edited, canceled on the second click; a day off taken and put back, and one
over a drop-in refused; a laptop in Los Angeles saving 16:00 and both
openings on Charlotte's clock; a child added at the family's price, priced,
charged as a pending fee, and removed with the fee canceled; drop-ins
approved (the parent told), declined, marked No-show only after the class
starts, priced and charged only after it ends; and Action Needed's drop-in
request and declined junior fee, and Open taking her to the session; and
juniors phase 2 for parents on the members' site (`juniors-play.spec.mjs`,
decision 0063): a member's child at the member prices with the days, days
off and Charlotte times and no cap or count anywhere on the page, a
non-member's child at the non-member prices, Register for Session to You're
In! and the family's Bookings, a full session refused in words with nothing
saved, the opening time before it opens, Drop-in only, Red Dot's Drop In
with no confirm line and an open date Approved at once with only the
parent's approval notice sent, a full Red Dot day Requested with the
confirm line back (decision 0070), Junior Elite's Request Drop-In and confirm line, two
drop-in dates asked for on Junior Elite, one approved by Tara's own call and
the other canceled by the parent, Can't Attend recorded, no saved card sending both actions to the card
step and Close back to the child, and a laptop in Los Angeles showing
Charlotte's times. One
worker, files in name order; the suite is not idempotent (cancel clinic is for
keeps), so reset between runs.

**Stripe pipeline**: `tests/stripe/run.sh` against stripe-mock (the permission refusal, decline codes, a success clearing a decline, dashboard refunds recorded once; since 20260928700001 a declined card end to end in section 16, with checks in sections 5, 9, 10 and 11 that a hold, a dropped connection and our own refusal decline nothing, and that a request Stripe refused (an `invalid_request_error`, which the webhook and `supabase/functions/_shared/stripe-errors.ts` now record with no decline code) blocks nobody; on a laptop with the Homebrew mock the dropped-connection checks are skipped):
SetupIntent, signed and unsigned webhooks, charge → processing → succeeded →
paid, refund → unpaid, decline → failed with a reason, and the switch off
proving nothing charges. Since 2026-09-27 (MVP audit items 3, 4, 11): Stripe's
livemode on each row and test money kept out of the Paid flag and the board
report; an early webhook attached by metadata; a stuck row retried as itself
and one past the key's lifetime held; a dropped connection (the harness stops
the mock container) retried rather than failed; a customer Stripe does not
have replaced by setup-intent and failed as no card by stripe-charge; a
deleted account never charged; `delete-account` deleting the Stripe customer;
and `stripe_cutover_to_live` end to end through the API. Since 2026-09-28:
`stripe-payouts` answering an admin with only four fields per payout and the
bank day as a UTC date, refusing a member (403) and a signed-out caller (401);
and `charge.dispute.*` landing on the fee its PaymentIntent names and nothing
else, a replay changing nothing, a late update never reopening a lost dispute,
and a dispute on anything the app did not charge recording nothing. Its last check runs
`tests/stripe/errors.test.ts` (Deno), which pins the error rule with the
Stripe SDK's own error objects, the branches stripe-mock cannot produce.

**Push pipeline**: `tests/push/run.sh` against `tests/push/mock-apns.ts`
(env from `tests/push/make-env.sh`, a throwaway P-256 key per run): the
secret header, unknown and malformed rows, no device, one good device (topic,
push type, collapse id, the row body verbatim, the unread count as badge, and
an ES256 provider token the mock verifies against the public key), `gone` and
`bad` tokens pruned, idempotency, `category: INVITATION` on an invitation
and on nothing else, `thread-id` as the clinic for a registration row and a
clinic row and absent when a row names none, Maria refused the audit columns
through PostgREST, and the trigger delivering through pg_net with nobody calling the
function by hand. The function is `supabase/functions/push/index.ts`. The
receiving end is checked by eye on the simulator: `tests/push/simctl-push.sh`
pushes `tests/push/simctl-invitation.apns` (the seeded invitation, in the
payload shape `index.ts` builds) or, with `--latest <email>`, a payload built
from that account's newest row.

**Trying to break it**: `tests/attack/run.sh`, by hand before a big merge or a
release (under a minute). On throwaway copies of the local database: 60 runs of
random real actions by adults, parents, Tara, a pro and Stripe while weeks pass,
with 17 rules checked after every action (nobody charged twice, nothing refunded
past what was paid, nobody charged for someone else, no double spot, nobody
becomes admin), then every function a signed-in person may call with blank, huge
and impossible values. It plants two old bugs and fails unless it catches both.
`tests/attack/README.md` lists every way in we thought of, and what tries it.

**Calendar feed**: `tests/calendar/run.sh` against the served `calendar-feed` function (decision 0029), sending no apikey and no JWT, as a calendar app does: Maria's feed from the seed by hand (one event, the invitation, tentative), then after registering, being pooled, placed, given court 4 and having a clinic canceled through the real RPCs, exactly her You're In! and Response Needed clinics; a property allowlist, no LOCATION / URL / DESCRIPTION, no "court" anywhere, no description; UTC times equal to Postgres's; `text/calendar; charset=utf-8`, CRLF, lines of at most 75 octets, a name with `, ; \` and a line break escaped and folded; bad, reset-away and deleted tokens a bare 404; POST 405; HEAD no body. It ends with `tests/calendar/ics.test.ts` (Deno: RFC 5545 escaping, octet folding that never splits a character, UTC). 48 checks, red under five function mutants.

**Clinic photos**: `tests/photos/run.sh` against the served `clinic-photo-upload` and `clinic-photo-purge` functions and the real Storage API (20261202000001): only Tara uploads (signed out 401, a player and a pro 403, bad and unknown clinics refused, a direct Storage API upload by anyone writes nothing); a JPEG carrying an Exif GPS block, XMP naming a place, ICC, a comment, a Photoshop block, a JFXX thumbnail carrying Exif and an image after its end is stored as the bare image byte for byte, under the clinic id in lower case; a PNG, junk, a cut-short file, over 1 MB after stripping (1.1 MB of scan data) and over 2 MB (with a Content-Length, and chunked) are refused with nothing written, while 1.5 MB of comments and 1.1 MB of APP0s that are not plain JFIF are stored as the bare image; a player on the message's audience downloads it and cannot upsert, PUT, move, copy, sign (one or several), list or delete, where Tara with the same requests signs one and several and lists the folder; someone not on the clinic and anyone signed out cannot download; a pro downloads and cannot sign; the purge refuses no token, an empty one, a player's, the anon key, the service role key and the token with a character changed, removes a photo of a clinic ended 90 days and a minute ago through the Storage API, keeps one a minute short of 90 days, and leaves the message and its `photo_paths`. 54 checks. `tests/photos/jpeg.test.ts` (Deno, 14) pins the allowlist strip: fill bytes, stuffed bytes, restart markers, an APPn between progressive scans, a second image after the end, JFXX and long or non-JFIF APP0s dropped, unknown markers and an over-long DQT refused, every allowed marker kept, 2 MB of restart markers; `tests/photos/body.test.ts` (Deno, 3) the streamed body limit with no Content-Length, which the local gateway hides by buffering a chunked request. Red with the strip skipped, any APP0 kept, the purge's key check removed or on the service role key, the read's operation gate removed or Tara's branch removed, 90 days 2 minutes and 89 days 23 hours 58 minutes for 90 days, and an insert policy put back.

**Reset link**: `tests/reset/run.sh` against the served `admin-reset-link`
function: signed out 401, a member 403, bad input 400, unknown player 404, a
deleted account 409 with no audit row; the link is the reset page with a token
hash and nothing else; one audit row naming the member and Tara; the token
works once; the password it sets is the one that signs in afterwards. The page
that finishes it, `web/reset.html`, is the browser suite's "reset page" test.

**GitHub Actions** on every pull request and every merge to main (`probes.yml`; `scripts/app-changed.sh` decides whether the app is built, `scripts/check-migrations-unchanged.sh` guards the migrations, and `tests/ci-gates-selftest.sh`, `tests/scripts-selftest.sh` and `tests/review/run.sh` test the gates, the scripts and the review page): `sql-probes`
(pinned CLI, `db reset`, the suite), `web-browser-tests` (the same pinned stack, the Playwright suite),
`stripe-pipeline` (the Stripe harness against stripe-mock), `push-pipeline`
(the push harness against a mock APNs), `ios-changes` (a Swift or
`project.yml` change? gates the next job so a docs PR does not wait on Xcode),
`ios-build-and-test` (XcodeGen, Debug and Release builds, unit tests, app-icon
gate, simulator chosen at run time), `copy-gate` (with `scripts/check-no-dots.sh` since 2026-10-01, decision 0034), `ui-test-record` ("UI tests passed on this pull request" since 2026-12-13, "UI tests passed on this exact code" before, 2026-10-01, passing on the CI job's green run or: `scripts/check-ui-test-record.sh` fails unless `docs/ui-test-runs.log` holds a green run of the whole suite for the fingerprint `scripts/app-fingerprint.sh` computes over the app, its tests, `project.yml`, the migrations and the seed; the runs are made on a Mac by `scripts/run-ui-tests.sh`, which holds a lock so two runs never overlap, resets the database, passes the service key, refuses skipped tests and writes the record), `secret-scan` (`scripts/secret-scan.sh`, which fails on a check that cannot run as well as on a match, 2026-10-13), `hosted-smoke` (read-only, printing its own count of hosted targets: every function taken from `scripts/hosted-smoke-functions.txt`, which `scripts/gen-smoke-functions.sh` writes from the schema and `check-doc-inventory.sh` keeps honest; every table, view, RPC and function must refuse a signed-out caller with 401/403, and the four functions the web admin calls from a browser must answer a preflight from the admin site with a 2xx and its origin; `scripts/hosted-smoke.sh`; on a pull request a function created in a migration file the PR adds reads PENDING instead of failing, since hosted is pushed after the merge, and `tests/smoke/pending.sh` proves the rule stays off on `main`, 2026-12-10),
`calendar-feed` (the calendar-feed harness against the served function), `migration-immutability`, `ios-ui-tests` (the whole XCUITest suite on iOS 27 against the throwaway `fxe-ci` project, reset to the seed first; the
job log keeps every assertion line, and since 2026-12-21 each test that failed
and then passed on xcodebuild's one retry is named as a warning and in the step
summary by `scripts/ui-test-retries.py`, without changing the verdict, pinned by
`tests/ui-test-retries-selftest.sh` in `sql-probes`; in
`ui-tests.yml` since 2026-12-12, pull requests only, with `ui-test-record`, so
no push run leaves a skipped copy of a required check; the iOS 27 job's
required check was renamed 2026-12-13 (every required name is in `.github/required-checks.txt`) so a stale
branch's old workflow cannot make a skipped check under the required name;
`scripts/check-required-checks.sh`, in "Docs are consistent", fails when a
name in `.github/required-checks.txt` is made by no job or by a job a push run
skips), `ios-26` in `ios-26.yml` (the same suite on iOS 26, the iPhone SE, since
2026-12-27: every night on main and on every version tag, on a pull request only when it changes how
these tests run, and then without recording a pass; code that already passed is not run again; `main-watch.yml` keeps one issue open while it is
red, and `scripts/check-ios26-tested.sh` says whether a tag passed, asked before every
App Store upload), and `doc-paths` ("Docs are consistent": `scripts/check-doc-paths.sh`,
every backtick-quoted repo path named in a Markdown file must exist, added
2026-09-12 because a doc pointing at a renamed file is the cheapest rot to
detect and the most expensive to obey; and `scripts/check-doc-claims.sh`,
added 2026-09-13: every probe, test and migration count in the current-state
docs equals the derived number, every decision is indexed, every Tara question
carries a status, and the human docs audit is not older than 45 days (the
date rules here and in `scripts/check-launch-checklist.sh` only warn on a pull
request or push since 2026-12-21, `DOC_DATES=warn`, audit finding E1; every
other rule still fails, `tests/doc-dates-selftest.sh` proves both, and the daily
`doc-dates.yml` job `dates` runs them strict and opens or updates one "Doc dates
overdue" issue, commenting when it is clear); since
2026-09-28 also `scripts/check-title-edge.sh`: every `.navigationTitle` has
`.crispTopEdge()`, or iOS 26 shows scrolled text through the title, and since 2026-09-29 the navy banner, and every `ToolbarItem` `.onNavy()`, decision 0033); `scripts/check-migration-versions.sh`: no two migrations share a version, since Supabase records one by its version string; `scripts/fix-doc-counts.py` rewrites the counts that check flags, run by hand after a merge). The
`sql-probes` job also runs `scripts/check-doc-inventory.sh`: every table,
view, enum, client RPC, edge function, probe, CI job and Swift file that
exists must be named in this file. Monthly and opt-in (`docs-audit.yml`): a
read-only model audit with the brief in `docs/audit-brief.md`, which opens an
issue with its findings; it runs only once `ANTHROPIC_API_KEY` is set as a
repository secret. Nightly (`backup.yml`): `pg_dump` of hosted (`public`, `auth`
and `supabase_migrations`, so a restore keeps the ledger `db push` reads),
encrypted with `age` to the public key in `.github/backup-recipient.txt`, to
an artifact, with a size floor so an empty dump fails loudly, and a keep-warm
query. Nightly too (`hosted-watch.yml`, 2026-10-01): the auth health endpoint answers, `scripts/hosted-smoke.sh` against production, and the admin site, `/app` and the privacy page answer 200, so a change to production between pull requests (a dashboard click, a pause, a platform upgrade) is caught the next morning. `review-watch.yml` opens a `tara-answers` issue whenever Tara saves on her review page (never her words). The website deploys itself on every merge that touches `web/` (`deploy-web.yml`, 2026-10-24): the job runs `scripts/deploy-web.sh` with a Vercel token from the repository's secrets, so the live site is still compared byte for byte with `main` and the job goes red if it differs. The day itself: `docs/launch-runbook.md`.

Merging: CI is the gate; there is no code review by a second person. Branch
protection on `main` requires all 15 checks green, admins included (`gh api
repos/Volee-Team/FXE/branches/main/protection`, 2026-11-14); no review
requirement.

---

## 10. Where decisions live

`docs/decisions/` (0001 to 0070, indexed with their status in
`docs/decisions/README.md`; among them 0008 push, 0009 Stripe card on file,
0013 Tara's 2026-09-21 review, 0025 the pro role, 0027 her laptop tools, 0037
per-person Charge, 0039 the note for Tara, 0040 Waive and her 2026-10-12
answers), `docs/roadmap.md` (plan of record),
`docs/launch-checklist.md` (what is left, and on whom), `docs/backlog.md`,
`docs/copy.md` (Tara's words), `docs/web-admin.md`, `docs/notifications.md`,
and `CLAUDE.md` (the working rules; the diary is `docs/changelog/`).

---

## 11. Deliberately not in v1

- **In-app purchase / Apple Pay for clinic fees.** Not required for a
  real-world service; card charges through Stripe keep Apple's cut off a $23 fee (decision 0009).
- **Auto-promoting from the Waitlist, auto-expiring invitations.** Tara
  picks every player and takes a spot back by hand. This is the product.
- **Showing players any capacity, count, court, or other player.**
- **Charging anyone on the app's own initiative.** Every charge is Tara's tap
  on one person's row (decisions 0013, 0037). Push and card payments are live;
  anything left is a checklist row.
- **Drag-and-drop courts and a category filter.** (The members' site has
  `fxeclinics.com`; the admin stays on `fxe-tennis-admin.vercel.app`.)

**The app people hold** (`app-promises.yml`, 2026-12-27): on every pull request,
`scripts/check-refusal-codes.sh` (the App Store version has words for each new
refusal) and `scripts/check-quiet-errors.sh` (no new line throws an error away).

**Production watch** (`production-watch.yml`, 2026-12-27): asked for every hour,
and started by GitHub every 3 to 8 hours in practice,
`scripts/check-production-health.sh` asks hosted whether the app crashed or
froze on a phone, whether a charge has waited over two hours, and whether
notifications fail to reach phones. `scripts/production-issues.sh` keeps one
`production` issue per problem, with no names in it, and closes it when the
problem is gone.

**Main watch** (`main-watch.yml`, 2026-12-27): after every run on `main`,
`scripts/check-main-runs.sh` says which workflow is red there now. A run that
only lacked a machine is started again; anything else is one `main-red` issue,
printed first in every new chat, and `gate.sh` refuses a merge while it is open.

**Bug log** (`scripts/check-bug-log.sh`, in `app-promises.yml`): a bug moved to
Fixed needs its row in `docs/bugs-that-got-through.md`, which it counts by month. **Guesses**
(`scripts/check-guesses.sh`): a new question for Tara needs an example, and each
new chat lists the rules live on our own default.

**Sign-up times watch** (`sign-up-times-watch.yml`, 2026-12-23): every quarter
hour on GitHub's machines, `scripts/check-week-opens-together.sh` asks hosted
whether each week's published adult clinics open for sign-up together, and keeps
one `sign-up-times` issue open for each week that does not.
