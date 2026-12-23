//
//  PlayerFlowUITests.swift
//  FXETennisUITests
//
//  The whole player journey, driven the way a person drives it: real taps, real
//  typing, real network to the LOCAL seeded database. This is the automation of
//  the manual walkthrough on 2026-08-12 that caught two bugs nothing else could
//  see — a profile decode failure (member shown non-member prices) and a broken
//  real sign-in. Both were invisible to the compiler and to all 143 SQL probes.
//
//  WHAT THIS CATCHES THAT NOTHING ELSE DOES
//    * decode failures between Postgres and Swift (date-only columns, enums)
//    * anything that only breaks once a real JWT is attached
//    * the wiring between a tap and the RPC it is supposed to call
//    * a screen that renders but shows the wrong person's data
//
//  PRECONDITIONS
//    supabase start && supabase db reset      (seed users + dev clinics exist)
//    DEBUG build, which points at http://localhost:54321
//
//  Run:
//    xcodebuild -project FXETennis.xcodeproj -scheme FXETennis \
//      -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
//
//  Every wait uses an explicit expectation rather than sleep(). A sleep that is
//  too short is a flaky test; a sleep that is long enough is a slow one.
//

import XCTest

final class PlayerFlowUITests: XCTestCase {

    /// Seeded member. See supabase/seed.sql.
    private let memberEmail = "maria@fxe.test"
    /// Seeded NON-member, used to prove pricing differs by membership.
    private let nonMemberEmail = "rob@fxe.test"
    private let seedPassword = "password"

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        // Signals the app to start signed out so each test controls its own
        // session, and suppresses the iOS "Save Password?" system sheet which
        // otherwise covers the UI mid-flow.
        app.launchArguments += ["-UITestMode", "-AppleKeyboardsAutocorrection", "0"]
        app.launchEnvironment["UITEST_SIGNED_OUT"] = "1"
        // CI has no local stack. xcodebuild hands TEST_RUNNER_FXE_SUPABASE_URL
        // to this process as FXE_SUPABASE_URL; pass it on so the Debug app
        // talks to the throwaway CI project instead of localhost. Absent
        // locally, so nothing changes on a laptop.
        for key in ["FXE_SUPABASE_URL", "FXE_SUPABASE_ANON_KEY"] {
            if let value = ProcessInfo.processInfo.environment[key] { app.launchEnvironment[key] = value }
        }
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    // MARK: - the money path

    /// Sign in as a member, land on Home, open a clinic, register, and confirm
    /// the status and the primary action both change. This is the flow Tara's
    /// players will do every week; if only one test ever runs, it is this one.
    func testMemberCanSignInBrowseAndRegister() {
        app.launch()
        signIn(as: memberEmail)

        // Home greets the actual person. "Hi, there" here means the profile
        // failed to decode — the exact bug found by hand on 2026-08-12.
        let greeting = app.staticTexts["home.greeting"]
        XCTAssertTrue(greeting.waitForExistence(timeout: 20),
                      "Home never appeared after sign-in")
        XCTAssertTrue(greeting.label.contains("Maria"),
                      "Greeting was '\(greeting.label)'. 'Hi, there' means the profile did not load.")

        // Open the first clinic on the browse list.
        openClinicsTab()
        let card = openClinicCard()
        XCTAssertTrue(card.waitForExistence(timeout: 20), "No clinic cards rendered")
        XCTAssertTrue(tapWhenReady(card), "Clinic card never became tappable")

        // Start from a known state rather than assuming a fresh database.
        ensureNotRegistered()

        let register = app.buttons["clinic.primaryAction"]
        XCTAssertTrue(register.waitForExistence(timeout: 10), "Clinic detail did not open")
        XCTAssertEqual(register.label, "Register", "Expected Register as the primary action")

        XCTAssertTrue(tapWhenReady(register), "Register never became tappable")

        // The server decides the resulting status; the app must reflect it.
        // Either outcome is legitimate depending on the window, so assert the
        // TRANSITION happened rather than hard-coding one status.
        let status = app.descendants(matching: .any).matching(identifier: "clinic.statusChip").firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 15),
                      "No status appeared after registering — the RPC may not have been called")

        // `StatusChip` deliberately collapses to ONE accessibility element and
        // publishes `status.accessibilityLabel`, spelled out for VoiceOver, so
        // `element.label` is that string and never the visible chip text. This
        // assertion previously compared against the visible words and failed on
        // a correct registration: it read 'Status: in the Player Pool' and
        // called it unexpected.
        //
        // Asserting the VoiceOver strings is the better test anyway. They are a
        // documented contract in docs/design-system.md, so this now pins the
        // accessibility behaviour as well as the state transition.
        XCTAssertTrue(
            ["Status: you're in", "Status: on the Waitlist"].contains(status.label),
            "Unexpected status after register: '\(status.label)'"
        )

        // And the single primary action must have followed the status.
        let after = app.buttons["clinic.primaryAction"]
        XCTAssertTrue(after.waitForExistence(timeout: 10))
        XCTAssertTrue(["Cancel Registration", "Leave Waitlist"].contains(after.label),
                      "Action did not follow status; got '\(after.label)'")
    }

    /// Registering and then backing out must leave the player with no live
    /// registration — the undo half of the loop, and the path most likely to
    /// leave orphaned rows if the RPC is wired wrong.
    func testPlayerCanUndoTheirRegistration() {
        app.launch()
        signIn(as: memberEmail)
        openClinicsTab()

        let card = openClinicCard()
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        XCTAssertTrue(tapWhenReady(card))

        ensureNotRegistered()

        let action = app.buttons["clinic.primaryAction"]
        XCTAssertTrue(action.waitForExistence(timeout: 10))
        if action.label == "Register" { XCTAssertTrue(tapWhenReady(action)) }

        let undo = app.buttons["clinic.primaryAction"]
        XCTAssertTrue(undo.waitForExistence(timeout: 15))
        XCTAssertTrue(["Cancel Registration", "Leave Waitlist"].contains(undo.label),
                      "Not in a registered state, cannot test undo")

        // First tap, then BACK OUT. Keeping the spot is the reason the dialog
        // exists, so it is asserted before the real cancellation.
        //
        // Verified on the simulator 2026-08-28: confirmationDialog presents as
        // a POPOVER anchored to the button here, which shows the destructive
        // choice but hides the cancel-role button — dismissal is tapping
        // anywhere outside. So the dialog-appeared assertion is the confirm
        // button, and backing out is an outside tap, not a "Keep my spot" tap.
        XCTAssertTrue(tapWhenReady(undo), "Undo button never became tappable")
        let confirmChoice = app.buttons["Yes, cancel my spot"].exists
            ? app.buttons["Yes, cancel my spot"] : app.buttons["Yes, leave the waitlist"]
        XCTAssertTrue(confirmChoice.waitForExistence(timeout: 6), "No confirmation dialog appeared")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(app.buttons["clinic.primaryAction"].waitForExistence(timeout: 6))
        XCTAssertTrue(["Cancel Registration", "Leave Waitlist"].contains(
            app.buttons["clinic.primaryAction"].label),
            "Backing out of the dialog lost the registration")

        // Now do it for real.
        XCTAssertTrue(tapDestructiveAndConfirm(app.buttons["clinic.primaryAction"]),
                      "Confirmation flow did not complete")

        // Back to an offer to register, and the status chip is gone.
        let back = app.buttons["clinic.primaryAction"]
        XCTAssertTrue(back.waitForExistence(timeout: 15))
        XCTAssertEqual(back.label, "Register",
                       "After undoing, the player should be able to register again")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "clinic.statusChip").firstMatch.exists,
                       "A status chip survived cancellation")
    }

    // MARK: - sign-up, the flow that was a dead end until 2026-08-15

    /// A brand new person creates an account and reaches a working app.
    ///
    /// This is the regression test for the worst bug this project has had that
    /// was not a security hole: `auth.signUp` created an auth user and nothing
    /// else, so a new player landed on a Home that greeted them "Good Evening,
    /// there!", quoted every price at the non-member rate, and had a Register
    /// button that silently did nothing. Nothing failed. Nothing logged. The
    /// app simply did not work, and only for people who had just joined, which
    /// is every single one of Tara's members on day one.
    ///
    /// The assertions below are chosen so that the ORIGINAL bug fails them:
    /// the greeting must contain the name that was typed, and a price must
    /// render. A test that only checked "we reached Home" would have passed
    /// against the broken build.
    func testNewUserCanSignUpAndReachAWorkingApp() {
        app.launch()

        // Unique per run: the auth user survives in the local database, so a
        // fixed address would pass once and then fail with "already
        // registered" forever after. Tests must not depend on a fresh reset.
        let unique = UUID().uuidString.prefix(8).lowercased()
        let email = "newplayer-\(unique)@fxe.test"
        let firstName = "Testcase"

        let toSignUp = app.buttons["auth.toggleMode"]
        XCTAssertTrue(toSignUp.waitForExistence(timeout: 20), "Sign-in screen never appeared")
        toSignUp.tap()

        let emailField = app.textFields["auth.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(email)

        let passwordField = app.secureTextFields["auth.password"]
        passwordField.tap()
        passwordField.typeText("testpassword123")
        dismissSavePasswordSheetIfPresent()

        app.buttons["auth.submit"].tap()
        dismissSavePasswordSheetIfPresent()

        // The profile screen must appear. Before the fix, sign-up went straight
        // to a broken Home, so reaching this screen at all is the fix working.
        let first = app.textFields["profile.firstName"]
        XCTAssertTrue(first.waitForExistence(timeout: 20),
                      "Profile screen never appeared after sign-up — the new user has no way to create an account")
        first.tap()
        first.typeText(firstName)

        let last = app.textFields["profile.lastName"]
        last.tap()
        last.typeText("Player")

        // Phone and rating are required since 2026-09-16 (Tara: "app needs to
        // ask every player for their rating.. and phone number").
        let phone = app.textFields["profile.phone"]
        XCTAssertTrue(phone.waitForExistence(timeout: 5))
        phone.tap()
        phone.typeText("7045550199")

        // Continue stays disabled until the membership question is answered,
        // because a silent default puts someone in the wrong pricing tier.
        let go = app.buttons["profile.continue"]
        XCTAssertTrue(go.waitForExistence(timeout: 10))
        XCTAssertFalse(go.isEnabled,
                       "Continue was enabled before the membership question was answered")

        app.buttons["profile.member.yes"].tap()
        // Decision 0044: the gender question is required too.
        XCTAssertFalse(go.isEnabled, "Continue was enabled before the gender question was answered")
        app.buttons["profile.gender.female"].tap()
        XCTAssertFalse(go.isEnabled, "Continue was enabled with no rating and no 'not playing'")
        // A parent who does not play answers this instead of a rating (Tara,
        // 2026-12-07); it completes the form on its own.
        let notPlaying = app.buttons["profile.notPlaying"]
        XCTAssertTrue(notPlaying.waitForExistence(timeout: 5), "No 'I am not planning on playing myself' choice")
        if !notPlaying.isHittable { app.swipeUp() }
        notPlaying.tap()
        XCTAssertTrue(notPlaying.isSelected, "'Not playing' did not show as chosen")
        XCTAssertTrue(go.isEnabled, "Continue stayed disabled with 'not playing' chosen")
        // Pills carry the VoiceOver label "USTA 3.0" (NTRPRating.displayName).
        // Picking one replaces "not playing": the two are one answer.
        let pill = app.buttons["USTA 3.0"].firstMatch
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "No rating pill to tap")
        if !pill.isHittable { app.swipeUp() }
        pill.tap()
        XCTAssertFalse(notPlaying.isSelected, "'Not playing' stayed chosen beside a rating")
        XCTAssertTrue(go.isEnabled, "Continue stayed disabled after a complete form")

        // The software keyboard is still up from the name fields and covers the
        // bottom of the form, so Continue exists and is enabled but is not
        // hittable. Scroll it into view rather than sleeping: a real player on a
        // small phone hits exactly this, and a test that cannot reach the button
        // is telling us something true about the layout.
        XCTAssertTrue(scrollUntilHittable(go), "Continue never became reachable")
        go.tap()

        // The waiver comes next (decision 0013): her checkbox sentence, a typed
        // full legal name, and the sign button stays disabled until both.
        // The box sits at the end of a long waiver. iOS 17 leaves it out of
        // the accessibility tree until it is scrolled near (iOS 18 and 26
        // do not), so on iOS 17 this failed while the waiver was on screen
        // (2026-10-01, iPhone 15). Wait for the screen, then scroll to the
        // box the way a person does.
        XCTAssertTrue(app.descendants(matching: .any)["waiver.screen"].waitForExistence(timeout: 20),
                      "Waiver never appeared after the profile")
        let agree = app.buttons["waiver.agree"]
        var swipes = 0
        while !agree.exists && swipes < 15 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(agree.waitForExistence(timeout: 5), "The waiver's agree box was not at its end")
        // Before the app, not over it (Alex, 2026-09-29): nothing of Home
        // exists while the waiver is on screen.
        XCTAssertFalse(app.staticTexts["home.greeting"].exists,
                       "Home was already there behind the waiver")
        XCTAssertFalse(app.tabBars.buttons["Clinics"].exists,
                       "The tab bar was already there behind the waiver")

        // Not now (John, 2026-12-10): into the app unsigned. Signing out and
        // in again asks again, and the rest of this test signs it.
        let notNow = app.buttons["waiver.notNow"]
        XCTAssertTrue(notNow.waitForExistence(timeout: 5), "No Not now on the waiver")
        if !notNow.isHittable { app.swipeUp() }
        notNow.tap()
        XCTAssertTrue(app.staticTexts["home.greeting"].waitForExistence(timeout: 20), "Not now did not open the app")
        keepScreenshot("waiver-not-now-home")
        signOut()
        let again = app.textFields["auth.email"]
        again.tap()
        again.typeText(email)
        let againPassword = app.secureTextFields["auth.password"]
        againPassword.tap()
        againPassword.typeText("testpassword123")
        app.buttons["auth.submit"].tap()
        dismissSavePasswordSheetIfPresent()
        XCTAssertTrue(app.descendants(matching: .any)["waiver.screen"].waitForExistence(timeout: 20),
                      "Signing in again did not ask for the waiver")
        // iOS 26 can raise Save Password late, over the waiver, after the
        // check above has given up (CI, 2026-12-11: agree "not hittable"
        // under the sheet, twice in one run). Look again before touching it.
        dismissSavePasswordSheetIfPresent()
        swipes = 0
        while !agree.exists && swipes < 15 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(agree.waitForExistence(timeout: 5), "The waiver's agree box was not at its end the second time")

        let sign = app.buttons["waiver.sign"]
        XCTAssertFalse(sign.isEnabled, "Sign was enabled before the box was ticked and a name typed")
        agree.tap()
        let name = app.textFields["waiver.name"]
        name.tap()
        name.typeText("Testcase Player")
        XCTAssertTrue(sign.waitForExistence(timeout: 5))
        if !sign.isHittable { app.swipeUp() }
        XCTAssertTrue(sign.isEnabled, "Sign stayed disabled after ticking and typing a full name")
        sign.tap()
        XCTAssertTrue(agree.waitForNonExistence(timeout: 20), "Waiver did not dismiss after signing")

        // The greeting must name the person who just signed up. "there" is the
        // exact symptom of the original bug.
        let greeting = app.staticTexts["home.greeting"]
        XCTAssertTrue(greeting.waitForExistence(timeout: 20),
                      "Never reached Home after completing the profile")
        XCTAssertTrue(greeting.label.contains(firstName),
                      "Greeting was '\(greeting.label)'. Not naming the new user means the profile did not save.")

        // And they must be a real player: a price rendering proves the profile
        // reached the view, which is what decides member vs non-member pricing.
        XCTAssertNotNil(firstClinicPriceLabel(),
                        "No price rendered for the new user, so their profile is not reaching the clinic list")
    }

    // MARK: - the bell

    /// The bell opens the notification center, rows are the seeded messages,
    /// and reading them clears the badge. Read state lives in the database,
    /// so the assertion at the end is that the bell's own label changed.
    func testPlayerCanReadNotificationsFromTheBell() {
        app.launch()
        signIn(as: memberEmail)

        let bell = app.buttons["home.bell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 20), "Home bell never appeared. Buttons on screen: \(app.buttons.allElementsBoundByIndex.map { "\($0.identifier)|\($0.label)" })")
        bell.tap()

        let rows = app.buttons.matching(identifier: "notifications.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20),
                      "No notification rows: the seed has two for Maria")
        XCTAssertGreaterThanOrEqual(rows.count, 2)
        // Tara's message has a way to answer it (2026-11-10): the seed's
        // "Courts are wet" row. Not tapped: it leaves the app for Mail.
        XCTAssertTrue(app.buttons["notifications.reply"].waitForExistence(timeout: 10),
                      "No Reply to Tara under Tara's seeded message")

        let markAll = app.buttons["notifications.markAllRead"]
        XCTAssertTrue(markAll.waitForExistence(timeout: 10), "The seed has unread rows for Maria")
        markAll.tap()
        // Gone once nothing is unread (2026-09-29; it was disabled until then,
        // and a greyed button failed the contrast audit): the database said
        // so, not the view.
        let cleared = NSPredicate(format: "exists == false")
        expectation(for: cleared, evaluatedWith: markAll)
        waitForExpectations(timeout: 10)

        app.buttons["notifications.done"].tap()
        XCTAssertTrue(bell.waitForExistence(timeout: 10))
        XCTAssertEqual(bell.label, "Notifications",
                       "Bell still reports unread after Mark all read: '\(bell.label)'")
    }

    // MARK: - editing your own details

    /// Change the phone number, save, and see it on Profile. The value is
    /// unique per run so the assertion cannot pass on a stale row, and the
    /// test restores nothing: Maria's phone is display-only data.
    func testPlayerCanEditTheirOwnDetails() {
        app.launch()
        signIn(as: memberEmail)
        dismissSavePasswordSheetIfPresent()
        openProfileTab()

        let edit = app.buttons["profile.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 20), "No Edit details button on Profile")
        // Clear of the floating tab bar (Profile is taller since My Children).
        for _ in 0..<3 where edit.frame.maxY > app.frame.height - 120 { app.swipeUp() }
        edit.tap()

        let phone = app.textFields["edit.phone"]
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
        let newPhone = "704-555-" + String(Int.random(in: 1000...9999))
        phone.tap()
        phone.press(forDuration: 1.0)
        app.menuItems["Select All"].tap()
        phone.typeText(newPhone)

        app.buttons["edit.save"].tap()

        // Back on Profile with the new value rendered from the reloaded session.
        XCTAssertTrue(app.staticTexts[newPhone].waitForExistence(timeout: 20),
                      "Profile never showed the new phone; the save did not reach the session")

        // The build line lives at the bottom of Profile and reads from the
        // bundle, so it can only be wrong if the bundle is.
        let version = app.staticTexts["profile.version"]
        app.swipeUp()
        XCTAssertTrue(version.waitForExistence(timeout: 10), "No version line on Profile")
        XCTAssertTrue(version.label.hasPrefix("Version "), "Version line reads: \(version.label)")
        signOut()
    }

    // MARK: - my clinics

    /// My Clinics (with Past) opens from Profile since 2026-09-26, when the
    /// Final Updates removed Home's "View All Clinics" button. It opens MY
    /// clinics, not the browse list. Either the empty state or a card is
    /// acceptable: which one depends on whether an earlier test left Maria
    /// registered, and both are correct.
    /// Tara, 2026-12-03: "players can change their rating" (20261204000001).
    /// From 2026-11-05 a set rating showed here as text only. Maria (3.5)
    /// picks 4.0, saves, and the database has 4.0; put back afterwards.
    func testPlayerChangesTheirOwnRating() throws {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let stack = ServiceRest(base: ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321", key: key)
        let maria = "a0000000-0000-0000-0000-000000000001"
        addTeardownBlock { try? stack.patch("players?id=eq.\(maria)", ["adult_rating": "3.5"]) }

        app.launch()
        signIn(as: memberEmail)
        dismissSavePasswordSheetIfPresent()
        openProfileTab()
        let edit = app.buttons["profile.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 20), "No Edit details button on Profile")
        for _ in 0..<3 where edit.frame.maxY > app.frame.height - 120 { app.swipeUp() }
        edit.tap()

        let current = app.buttons["USTA 3.5"]
        XCTAssertTrue(current.waitForExistence(timeout: 10), "The rating is not offered to change")
        XCTAssertTrue(current.isSelected, "Her current 3.5 is not the one selected")
        let higher = app.buttons["USTA 4.0"]
        XCTAssertTrue(higher.exists, "No 4.0 to pick")
        higher.tap()
        app.buttons["edit.save"].tap()
        XCTAssertTrue(app.buttons["profile.edit"].waitForExistence(timeout: 20), "Save did not return to Profile")

        let deadline = Date().addingTimeInterval(10)
        var saved = ""
        while Date() < deadline {
            saved = (try? rating(stack, maria)) ?? ""
            if saved == "4" || saved == "4.0" { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(saved == "4" || saved == "4.0", "the database has \(saved), not 4.0")
    }

    /// Tara, 2026-12-07: a parent who does not play says so instead of a
    /// rating. Maria (3.5) picks "I am not planning on playing myself" in
    /// Edit details, saves, and the database has no rating; reopening shows
    /// that choice. Put back afterwards.
    func testPlayerSaysTheyAreNotPlaying() throws {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let stack = ServiceRest(base: ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321", key: key)
        let maria = "a0000000-0000-0000-0000-000000000001"
        addTeardownBlock { try? stack.patch("players?id=eq.\(maria)", ["adult_rating": "3.5"]) }

        app.launch()
        signIn(as: memberEmail)
        dismissSavePasswordSheetIfPresent()
        openProfileTab()
        let edit = app.buttons["profile.edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 20), "No Edit details button on Profile")
        for _ in 0..<3 where edit.frame.maxY > app.frame.height - 120 { app.swipeUp() }
        edit.tap()

        let notPlaying = app.buttons["edit.notPlaying"]
        XCTAssertTrue(notPlaying.waitForExistence(timeout: 10), "No 'not playing' choice in Edit details")
        XCTAssertFalse(notPlaying.isSelected, "'Not playing' chosen for a player with a rating")
        if !notPlaying.isHittable { app.swipeUp() }
        notPlaying.tap()
        XCTAssertFalse(app.buttons["USTA 3.5"].isSelected, "Her 3.5 stayed chosen beside 'not playing'")
        app.buttons["edit.save"].tap()
        XCTAssertTrue(app.buttons["profile.edit"].waitForExistence(timeout: 20), "Save did not return to Profile")

        let deadline = Date().addingTimeInterval(10)
        var saved = ""
        while Date() < deadline {
            saved = (try? rating(stack, maria)) ?? ""
            if saved == "<null>" { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertEqual(saved, "<null>", "the database kept a rating (\(saved)) after 'not playing'")

        for _ in 0..<3 where edit.frame.maxY > app.frame.height - 120 { app.swipeUp() }
        edit.tap()
        XCTAssertTrue(app.buttons["edit.notPlaying"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["edit.notPlaying"].isSelected, "Reopening did not show 'not playing'")
    }

    private func rating(_ stack: ServiceRest, _ player: String) throws -> String {
        var request = URLRequest(url: URL(string: "\(stack.base)/rest/v1/players?id=eq.\(player)&select=adult_rating")!)
        request.setValue(stack.key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(stack.key)", forHTTPHeaderField: "Authorization")
        let done = DispatchSemaphore(value: 0)
        var body = Data()
        URLSession.shared.dataTask(with: request) { data, _, _ in body = data ?? Data(); done.signal() }.resume()
        _ = done.wait(timeout: .now() + 20)
        let rows = try JSONSerialization.jsonObject(with: body) as? [[String: Any]]
        return rows?.first?["adult_rating"].map { "\($0)" } ?? ""
    }

    func testProfileOpensMyClinics() {
        app.launch()
        signIn(as: memberEmail)
        dismissSavePasswordSheetIfPresent()

        XCTAssertFalse(app.buttons["home.viewMyClinics"].exists, "Home still carries the removed View All Clinics button")
        // Final Updates p.1 items 3 to 5, true in any state: Home shows the
        // open list or the blue button, never both and never neither.
        let openList = app.descendants(matching: .any).matching(identifier: "home.openList").firstMatch
        let blue = app.buttons["home.viewOpenClinics"]
        let one = NSPredicate { _, _ in openList.exists != blue.exists }
        expectation(for: one, evaluatedWith: nil)
        waitForExpectations(timeout: 20)
        openProfileTab()
        let link = app.buttons["profile.myClinics"]
        XCTAssertTrue(link.waitForExistence(timeout: 20), "No My Clinics link on Profile")
        link.tap()

        XCTAssertTrue(app.navigationBars["My Clinics"].waitForExistence(timeout: 10),
                      "Profile's My Clinics did not open My Clinics")
        // Either state is a pass; which one depends on earlier tests. Query
        // by identifier across every element type: SwiftUI reports a VStack
        // with an identifier as a group, not an "other element", and a
        // NavigationLink as a button or a cell depending on the container.
        let card = app.descendants(matching: .any).matching(identifier: "myClinics.card").firstMatch
        let empty = app.descendants(matching: .any).matching(identifier: "myClinics.empty").firstMatch
        let either = NSPredicate { _, _ in card.exists || empty.exists }
        expectation(for: either, evaluatedWith: nil)
        waitForExpectations(timeout: 15)
        XCTAssertFalse(app.buttons.matching(identifier: "clinic.card").firstMatch.exists,
                       "My Clinics rendered the browse list's cards")
    }

    // MARK: - pricing, which is money and therefore worth a UI test

    /// The same clinic must quote different prices to a member and a non-member.
    /// A single price on both would mean the profile is not reaching the view —
    /// which is precisely how the 2026-08-12 decode bug presented.
    func testMemberAndNonMemberSeeDifferentPrices() {
        app.launch()
        signIn(as: memberEmail)
        let memberPrice = firstClinicPriceLabel()
        XCTAssertNotNil(memberPrice, "No price rendered for the member")

        signOut()
        signIn(as: nonMemberEmail)
        let nonMemberPrice = firstClinicPriceLabel()
        XCTAssertNotNil(nonMemberPrice, "No price rendered for the non-member")

        XCTAssertNotEqual(memberPrice, nonMemberPrice,
                          "Member and non-member saw the same price (\(memberPrice ?? "nil")). "
                          + "Tara's table is 60min $18/$23, 90min $22/$28.")
    }

    // MARK: - the safety rule, asserted from the outside

    /// Hard rule 1, checked at the only layer that ultimately matters: the
    /// glass. The database probes prove the data cannot be fetched; this proves
    /// no screen renders it anyway.
    func testPlayerNeverSeesHiddenInformation() {
        app.launch()
        signIn(as: memberEmail)
        openClinicsTab()

        let card = openClinicCard()
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        XCTAssertTrue(tapWhenReady(card))
        XCTAssertTrue(app.buttons["clinic.primaryAction"].waitForExistence(timeout: 10))

        let screen = app.descendants(matching: .any)
            .allElementsBoundByIndex
            .compactMap { $0.isHittable ? $0.label : nil }
            .joined(separator: " | ")
            .lowercased()

        for forbidden in ["spots left", "spots remaining", "max:", "capacity",
                          "court 1", "court 2", "court 3", "court 4", "court 5",
                          "registered", "waitlist", "foxcroft"] {
            XCTAssertFalse(screen.contains(forbidden),
                           "Player-facing screen leaked '\(forbidden)'. See hard rule 1.")
        }
    }

    /// iOS offers to save the password after a successful sign-in. It is a
    /// SpringBoard sheet that covers the whole app, so every subsequent query
    /// finds nothing and the run dies with a misleading "not hittable" error.
    /// Diagnosed 2026-08-12 from the element dump, which contained exactly two
    /// buttons: 'Not Now' and 'Save'.
    private func dismissSavePasswordSheetIfPresent() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for source in [app!, springboard] {
            let notNow = source.buttons["Not Now"]
            if notNow.waitForExistence(timeout: 3) {
                notNow.tap()
                return
            }
        }
    }

    /// Scrolls the containing scroll view until `element` is actually hittable.
    ///
    /// `exists` and `isEnabled` are both true for a control sitting under the
    /// software keyboard or below the fold, so waiting on those and then tapping
    /// fails with a misleading "never became tappable". Swiping a bounded number
    /// of times keeps a layout regression a failure rather than a hang.
    @discardableResult
    /// Hittable AND wholly on screen, clear of the home indicator. "Hittable"
    /// alone passed for a Continue button whose top edge sat 8 points above
    /// the bottom of an iPhone 15 (iOS 17), and the tap landed on the home
    /// bar instead (2026-10-01). A person scrolls it fully into view; so do we.
    private func scrollUntilHittable(_ element: XCUIElement, maxSwipes: Int = 5) -> Bool {
        guard element.waitForExistence(timeout: 10) else { return false }
        let bottom = app.windows.firstMatch.frame.maxY - 40
        for _ in 0..<maxSwipes {
            if element.isHittable && element.frame.maxY <= bottom { return true }
            app.swipeUp()
        }
        return element.isHittable
    }

    /// Destructive actions confirm first as of 2026-08-28. The dialog's confirm
    /// button deliberately carries a DIFFERENT label than the button that opened
    /// it, so this helper taps the action and then whichever confirm appears.
    private func tapDestructiveAndConfirm(_ element: XCUIElement) -> Bool {
        guard tapWhenReady(element) else { return false }
        for label in ["Yes, cancel my spot", "Yes, leave the waitlist"] {
            let confirm = app.buttons[label]
            if confirm.waitForExistence(timeout: 4) { confirm.tap(); return true }
        }
        return false
    }

    /// Waits for the element and taps it, scrolling it up into view when it
    /// sits below the screen. On the iPhone SE the Waitlist place line
    /// (1.1.1) pushes Leave Waitlist under the tab bar (seen in CI,
    /// 2026-12-07: the button at y 630.5, the tab bar from 619), where a
    /// person scrolls and the test, until then, did not.
    private func tapWhenReady(_ element: XCUIElement, timeout: TimeInterval = 20) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let window = app.windows.firstMatch.frame
        var swipes = 0
        while Date() < deadline {
            if element.exists && element.isHittable { element.tap(); return true }
            if element.exists, swipes < 4, element.frame.minY > window.minY + window.height * 0.6 {
                app.swipeUp(velocity: .slow)
                swipes += 1
            } else {
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            }
        }
        return false
    }

    /// Leaves the open clinic with NO live registration, whatever state it was
    /// in. Tests must not depend on the database being freshly seeded — a
    /// previous run, or a human poking at the simulator, will have left rows
    /// behind. Each test brings the world to a known state itself.
    private func ensureNotRegistered() {
        let action = app.buttons["clinic.primaryAction"]
        guard action.waitForExistence(timeout: 15) else { return }
        if ["Cancel Registration", "Leave Waitlist"].contains(action.label) {
            _ = tapDestructiveAndConfirm(action)
            let back = app.buttons["clinic.primaryAction"]
            _ = back.waitForExistence(timeout: 15)
        }
    }

    // MARK: - a declined card (decision 0024)

    /// Tara, question 78: "Cannot sign up without proper, transactional card.
    /// App needs to tell them why their card isn’t working." Dana's card is
    /// on file and its last charge was declined for insufficient funds.
    /// Profile says why, under the card; Register is refused with the same
    /// words, nothing is registered, and the card step opens (closable,
    /// because a card is on file and the rest of the app works).
    func testADeclinedCardSaysWhyAndHoldsNoSpot() throws {
        let stack = try declinedCardFixture()
        app.launch()
        signIn(as: "dana@fxe.test")
        XCTAssertTrue(app.staticTexts["home.greeting"].waitForExistence(timeout: 20), "Home never appeared")

        // Profile: the card, and why it is not working, in Tara's words.
        openProfileTab()
        let decline = app.staticTexts["profile.cardDecline"]
        XCTAssertTrue(decline.waitForExistence(timeout: 15), "No decline under the card on Profile")
        XCTAssertEqual(decline.label, "Declined: Insufficient funds (NSF)")
        XCTAssertEqual(app.staticTexts["profile.cardLabel"].label, "•••• 4242")
        XCTAssertTrue(app.buttons["profile.addCard"].exists, "Change card sits beside it")
        XCTAssertEqual(app.buttons["profile.addCard"].label, "Change card")

        // Register is refused, says why, and opens the card step.
        openClinicsTab()
        let card = openClinicCard()
        XCTAssertTrue(tapWhenReady(card), "Clinic card never became tappable")
        let register = app.buttons["clinic.primaryAction"]
        XCTAssertTrue(register.waitForExistence(timeout: 15))
        XCTAssertEqual(register.label, "Register")
        XCTAssertTrue(tapWhenReady(register))
        let close = app.buttons["cardStep.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), "The card step did not open after the refusal")
        XCTAssertEqual(app.staticTexts["profile.cardDecline"].firstMatch.label, "Declined: Insufficient funds (NSF)",
                       "the step shows the card and why it was declined")
        close.tap()
        XCTAssertFalse(close.waitForExistence(timeout: 2) && close.isHittable, "Close did not close the step")

        // The clinic page kept the reason, and nothing moved.
        XCTAssertTrue(app.staticTexts["Declined: Insufficient funds (NSF)"].waitForExistence(timeout: 10),
                      "The refusal did not say why")
        XCTAssertEqual(app.buttons["clinic.primaryAction"].label, "Register", "A refusal must not register")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "clinic.statusChip").firstMatch.exists)
        XCTAssertEqual(try stack.count("registrations?player_id=eq.a0000000-0000-0000-0000-000000000004&status=neq.canceled"), 0,
                       "the database agrees: no registration for Dana")
    }

    /// Decision 0041 item 1, Tara: "Let people view clinics before requiring
    /// a credit card ... It stopped me from even looking." Payments on, Dana
    /// has no card: she reaches Home and the clinic list with nothing in the
    /// way; Register is refused, says so, and opens the card step, which
    /// closes; nothing is registered. This is also all Apple's reviewer sees,
    /// who has no card to add.
    func testNoCardIsNoWallRegisterAsksForOne() throws {
        let stack = try noCardFixture()
        app.launch()
        signIn(as: "dana@fxe.test")
        XCTAssertTrue(app.staticTexts["home.greeting"].waitForExistence(timeout: 20), "Home never appeared")
        XCTAssertFalse(app.buttons["cardStep.close"].waitForExistence(timeout: 3), "A card wall opened before she could look")

        openClinicsTab()
        let card = openClinicCard()
        XCTAssertTrue(tapWhenReady(card), "Clinic card never became tappable")
        let register = app.buttons["clinic.primaryAction"]
        XCTAssertTrue(register.waitForExistence(timeout: 15))
        XCTAssertEqual(register.label, "Register")
        XCTAssertTrue(tapWhenReady(register))
        let close = app.buttons["cardStep.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), "Register did not open the card step")
        close.tap()
        XCTAssertFalse(close.waitForExistence(timeout: 2) && close.isHittable, "Close did not close the step")

        XCTAssertTrue(app.staticTexts["Add a card on your Profile to register."].waitForExistence(timeout: 10),
                      "The refusal did not say why")
        XCTAssertEqual(app.buttons["clinic.primaryAction"].label, "Register", "A refusal must not register")
        XCTAssertEqual(try stack.count("registrations?player_id=eq.a0000000-0000-0000-0000-000000000004&status=neq.canceled"), 0,
                       "the database agrees: no registration for Dana")
    }

    private func noCardFixture() throws -> ServiceRest {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let stack = ServiceRest(base: ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321", key: key)
        addTeardownBlock { try? stack.patch("app_settings?key=eq.payments_enabled", ["value": "false"]) }
        try stack.patch("app_settings?key=eq.payments_enabled", ["value": "true"])
        return stack
    }

    /// Payments on, a card on Dana's account and a decline on it, through
    /// the local stack's REST API as service_role: no client may write any
    /// of the three (hard rule 8), which is the point of the feature. Put
    /// back afterwards. Needs TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY (the local
    /// stack's key from `supabase status`); skipped without it, as on CI,
    /// whose UI job has no stack.
    private func declinedCardFixture() throws -> ServiceRest {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let stack = ServiceRest(base: ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321", key: key)
        let dana = "accounts?id=eq.66666666-6666-6666-6666-666666666666"
        let restore: () -> Void = {
            try? stack.patch("app_settings?key=eq.payments_enabled", ["value": "false"])
            try? stack.patch(dana, ["stripe_customer_id": nil, "card_brand": nil, "card_last4": nil, "card_added_at": nil])
            try? stack.patch(dana, ["card_declined_at": nil, "card_decline_code": nil])
        }
        addTeardownBlock(restore)
        try stack.patch("app_settings?key=eq.payments_enabled", ["value": "true"])
        // The card first (saving one clears a decline), then the decline, as
        // the webhook would leave them after a charge Stripe declined.
        try stack.patch(dana, ["stripe_customer_id": "cus_uitest_dana", "card_brand": "visa", "card_last4": "4242",
                               "card_added_at": ISO8601DateFormatter().string(from: Date())])
        try stack.patch(dana, ["card_declined_at": ISO8601DateFormatter().string(from: Date()),
                               "card_decline_code": "insufficient_funds"])
        return stack
    }

    // MARK: - the required-update gate

    /// 20261130000005: an app below app_settings.min_app_version ('1.0.0' in
    /// the migration) is replaced by the update screen once signed in; the
    /// same app at its real version opens Home. FXE_FAKE_APP_VERSION is
    /// honoured by DEBUG builds only (AppVersion.bundleVersion).
    func testAnAppBelowTheMinimumIsAskedToUpdate() {
        app.launchEnvironment["FXE_FAKE_APP_VERSION"] = "0.9.0"
        app.launch()
        signIn(as: memberEmail)

        let message = app.staticTexts["update.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 20), "The update screen never appeared for 0.9.0")
        XCTAssertEqual(message.label, "Please update FXE Tennis to keep using it.")
        let update = app.buttons["update.button"]
        XCTAssertTrue(update.exists, "No Update button")
        XCTAssertEqual(update.label, "Update")
        XCTAssertFalse(app.staticTexts["home.greeting"].exists, "Home showed behind the update screen")
        keepScreenshot("update-required-0.9.0")

        // The real version: no update screen, Home.
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "FXE_FAKE_APP_VERSION")
        app.launch()
        signIn(as: memberEmail)
        XCTAssertTrue(app.staticTexts["home.greeting"].waitForExistence(timeout: 20),
                      "Home never appeared at the real version")
        XCTAssertFalse(app.staticTexts["update.message"].exists, "The update screen showed at the real version")
        keepScreenshot("home-at-the-real-version")
    }

    /// A screenshot kept in the result bundle even when the test passes
    /// (CLAUDE.md: UI changes are verified by screenshots read back).
    private func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: - helpers

    private func signIn(as email: String) {
        let emailField = app.textFields["auth.email"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 20), "Sign-in screen never appeared")
        emailField.tap()
        emailField.typeText(email)

        let passwordField = app.secureTextFields["auth.password"]
        passwordField.tap()
        passwordField.typeText(seedPassword)

        app.buttons["auth.submit"].tap()
        dismissSavePasswordSheetIfPresent()

        // A visible error here is usually the backend, not the app: an empty
        // local DB, or GoTrue rejecting a seeded user with null token columns.
        let error = app.staticTexts["auth.error"]
        if error.waitForExistence(timeout: 4) {
            XCTFail("Sign-in failed: \(error.label). Is `supabase db reset` current?")
        }
    }

    /// Open the Profile tab. On the iOS 26 simulator the floating tab bar
    /// drops the first tap now and then (2026-09-12: two of three runs, and
    /// a hand-driven session needed two taps too), so wait briefly and tap
    /// once more before calling it a failure. Backlog has the note.
    /// Open the Clinics tab, the browse list, which lists every upcoming
    /// clinic whatever the player holds. Tests that need "a clinic" start here
    /// since 2026-09-26: Home now shows only the player's own clinics and what
    /// is open to them (Final Updates), so what it lists depends on state an
    /// earlier test left behind. Same second-tap retry as the Profile tab.
    private func openClinicsTab() {
        // The tab bar's button, not any other element labelled "Clinics"
        // (a second match made the plain query ambiguous in the player tests).
        let tab = app.tabBars.buttons["Clinics"].exists ? app.tabBars.buttons["Clinics"] : app.buttons["Clinics"].firstMatch
        tab.tap()
        let card = app.buttons.matching(identifier: "clinic.card").firstMatch
        if !card.waitForExistence(timeout: 5) {
            tab.tap()
        }
        XCTAssertTrue(card.waitForExistence(timeout: 20), "Clinics tab never listed a clinic")
    }

    private func openProfileTab() {
        app.buttons["Profile"].tap()
        if !app.buttons["profile.signOut"].waitForExistence(timeout: 5) {
            app.buttons["Profile"].tap()
        }
        XCTAssertTrue(app.buttons["profile.signOut"].waitForExistence(timeout: 15), "Profile never opened")
    }

    private func signOut() {
        // The save-password sheet can land late, after sign-in has already
        // returned. Clear it defensively before touching the tab bar.
        dismissSavePasswordSheetIfPresent()
        // SwiftUI's TabView replaces a tab item's accessibilityIdentifier with
        // the SF Symbol name ('person.fill'), so querying by identifier finds
        // nothing. The visible label is stable and is what a user reads.
        openProfileTab()
        let out = app.buttons["profile.signOut"]
        XCTAssertTrue(out.waitForExistence(timeout: 10), "No sign-out control on Profile")
        // Profile is taller than the screen since My Children (decision 0061):
        // bring Sign Out up from under the floating tab bar before tapping it.
        for _ in 0..<3 where out.frame.maxY > app.frame.height - 120 { app.swipeUp() }
        out.tap()
        XCTAssertTrue(app.textFields["auth.email"].waitForExistence(timeout: 15),
                      "Sign-out did not return to the auth screen")
    }

    /// The price line on the first clinic card, e.g. "60 min, $18".
    private func firstClinicPriceLabel() -> String? {
        let price = app.staticTexts.matching(identifier: "clinic.price").firstMatch
        guard price.waitForExistence(timeout: 20) else { return nil }
        return price.label
    }

    /// The seeded clinic that is open to a member, by name, not "the first
    /// card": the pro's seeded Today Drill runs 00:30 to 01:30 New York and
    /// heads the list while it runs, which failed three tests when the suite
    /// ran at 00:49 (2026-09-29). A test must not depend on the clock.
    func openClinicCard() -> XCUIElement {
        app.buttons.matching(identifier: "clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Tuesday Ladies")).firstMatch
    }

}

/// PostgREST as service_role, synchronously, for UI-test fixtures only.
struct ServiceRest {
    let base: String
    let key: String

    private func send(_ method: String, _ path: String, _ body: Data?) throws -> Data {
        var request = URLRequest(url: URL(string: "\(base)/rest/v1/\(path)")!)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        var result: Result<Data, Error> = .failure(URLError(.timedOut))
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error { result = .failure(error) }
            else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                result = .failure(NSError(domain: "ServiceRest", code: http.statusCode,
                                          userInfo: [NSLocalizedDescriptionKey: String(data: data ?? Data(), encoding: .utf8) ?? ""]))
            } else { result = .success(data ?? Data()) }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 20)
        return try result.get()
    }

    func patch(_ path: String, _ fields: [String: String?]) throws {
        let json = fields.mapValues { $0.map { $0 as Any } ?? NSNull() }
        _ = try send("PATCH", path, try JSONSerialization.data(withJSONObject: json))
    }

    /// One row in, its id back.
    @discardableResult
    func insert(_ table: String, _ fields: [String: Any]) throws -> String {
        var request = URLRequest(url: URL(string: "\(base)/rest/v1/\(table)")!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("return=representation", forHTTPHeaderField: "Prefer")
        request.httpBody = try JSONSerialization.data(withJSONObject: fields)
        var result: Result<Data, Error> = .failure(URLError(.timedOut))
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error { result = .failure(error) }
            else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                result = .failure(NSError(domain: "ServiceRest", code: http.statusCode,
                                          userInfo: [NSLocalizedDescriptionKey: String(data: data ?? Data(), encoding: .utf8) ?? ""]))
            } else { result = .success(data ?? Data()) }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 20)
        let rows = try JSONSerialization.jsonObject(with: try result.get()) as? [[String: Any]]
        guard let id = rows?.first?["id"] as? String else { throw NSError(domain: "ServiceRest", code: 0) }
        return id
    }

    /// The ids of the rows a filter matches.
    func ids(_ path: String) throws -> [String] {
        let rows = try JSONSerialization.jsonObject(with: try send("GET", path + "&select=id", nil)) as? [[String: Any]]
        return rows?.compactMap { $0["id"] as? String } ?? []
    }

    func delete(_ path: String) throws {
        _ = try send("DELETE", path, nil)
    }

    func count(_ path: String) throws -> Int {
        let rows = try JSONSerialization.jsonObject(with: try send("GET", path + "&select=id", nil)) as? [Any]
        return rows?.count ?? -1
    }

}
