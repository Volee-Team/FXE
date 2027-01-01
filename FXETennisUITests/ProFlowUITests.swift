//
//  ProFlowUITests.swift
//  FXETennisUITests
//
//  A pro's phone (decision 0025), walked against the local stack on a fresh
//  seed. The seed makes pro@fxe.test a pro through admin_set_pro and puts
//  "Today Drill" on today's New York date with Lena Brooks (court 1) and Theo
//  Grant You're In! (supabase/seed.sql). The server side is pinned by
//  tests/sql/pro_role.sql; this is what the pro actually gets on screen.
//
//  The test leaves the database as it found it (No-show, then Came again), so
//  a second run without a reset starts from the same state.
//

import XCTest

final class ProFlowUITests: XCTestCase {
    private let pro = "pro@fxe.test"
    private let member = "maria@fxe.test"
    private let admin = "tara@fxe.test"
    private let seedPassword = "password"
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-UITestMode", "-AppleKeyboardsAutocorrection", "0"]
        app.launchEnvironment["UITEST_SIGNED_OUT"] = "1"
        // The same pass-through as the other UI test files: a Debug app
        // pointed at another backend by the runner's environment.
        for key in ["FXE_SUPABASE_URL", "FXE_SUPABASE_ANON_KEY"] {
            if let value = ProcessInfo.processInfo.environment[key] { app.launchEnvironment[key] = value }
        }
    }

    /// The pro signs in, has a Manage tab that is the pro's and not Tara's
    /// (since 2026-11-07, at Tara's word; it was Today), sees today's clinic
    /// under TODAY with its two players and their courts, gives Theo a court and
    /// takes it back (read back from the server's answer), marks Lena a
    /// No-show, and finds no Invite, no Player Pool and no price anywhere on
    /// the tab.
    func testProSeesTodayAndMarksANoShow() throws {
        try skipBeforeTodayDrillStarts()
        app.launch()
        signIn(as: pro)

        XCTAssertTrue(todayTab.appears(within: 10), "A pro has no Manage tab")

        openToday()
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "admin.clinic.card").firstMatch.appears(within: 3),
                       "A pro was given Tara's Manage")
        XCTAssertTrue(app.staticTexts["TODAY"].appears(within: 20), "No TODAY heading on the pro's week")
        XCTAssertTrue(app.staticTexts["Today Drill"].appears(within: 20),
                      "Today's seeded clinic is not on the Today tab. Texts: \(app.staticTexts.allElementsBoundByIndex.map(\.label).prefix(30))")
        XCTAssertTrue(app.staticTexts["Lena Brooks"].appears(within: 10), "Lena is not listed")
        XCTAssertTrue(app.staticTexts["Theo Grant"].exists, "Theo is not listed")
        // Decision 0066: each adult's rating beside the name (the seed's
        // Lena 3.5, Theo 3.0).
        let ratings = app.staticTexts.matching(identifier: "pro.rating").allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(ratings.contains("rated 3.5") && ratings.contains("rated 3.0"), "Ratings were \(ratings)")
        // Tara, 2026-12-10: member or not beside the rating (the seed's Lena
        // a member, Theo not).
        let members = app.staticTexts.matching(identifier: "pro.member").allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(members.contains("Member") && members.contains("Non-member"), "Member status was \(members)")
        let lenaCourt = app.buttons.matching(identifier: "pro.court")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Lena Brooks, court 1'")).firstMatch
        XCTAssertTrue(lenaCourt.exists, "Lena's court is not shown")
        keepScreenshot("1 Manage tab, as the pro")

        // A court for Theo, then none again (the seed has him on no court).
        let theoCourt = app.buttons.matching(identifier: "pro.court")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Theo Grant'")).firstMatch
        XCTAssertTrue(theoCourt.appears(within: 10), "No court menu on Theo's row")
        theoCourt.tap()
        XCTAssertTrue(app.buttons["Court 3"].appears(within: 10), "The court menu did not open")
        app.buttons["Court 3"].tap()
        expectation(for: NSPredicate(format: "label CONTAINS[c] 'court 3'"), evaluatedWith: theoCourt)
        waitForExpectations(timeout: 15)
        keepScreenshot("1b Theo on court 3")
        theoCourt.tap()
        XCTAssertTrue(app.buttons["No court"].appears(within: 10))
        app.buttons["No court"].tap()
        expectation(for: NSPredicate(format: "label CONTAINS[c] 'no court'"), evaluatedWith: theoCourt)
        waitForExpectations(timeout: 15)

        // Came -> No-show, asserted from the toggle's own label, which is
        // rebuilt from pro_today() after the RPC returns.
        let lena = app.buttons.matching(identifier: "pro.noShowToggle")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Lena Brooks'")).firstMatch
        XCTAssertTrue(lena.appears(within: 10), "No Came / No-show control on Lena's row")
        if lena.label.localizedCaseInsensitiveContains("no-show") {
            // A previous run stopped half way: start from Came.
            lena.tap()
            expectation(for: NSPredicate(format: "label CONTAINS[c] 'came'"), evaluatedWith: lena)
            waitForExpectations(timeout: 15)
        }
        lena.tap()
        expectation(for: NSPredicate(format: "label CONTAINS[c] 'no-show'"), evaluatedWith: lena)
        waitForExpectations(timeout: 15)
        keepScreenshot("2 Lena marked No-show")

        // The clinic started at 00:30, so Late cancel is offered on each row.
        XCTAssertTrue(app.buttons["Late cancel Lena Brooks"].exists, "No Late cancel on Lena's row")

        // Nothing of Tara's: no Invite, no Player Pool, no money.
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'invite'")).count, 0,
                       "An Invite control reached a pro")
        XCTAssertFalse(app.staticTexts["Waitlist"].exists, "The Waitlist reached a pro")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '$'")).count, 0,
                       "A price reached a pro: \(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '$'")).allElementsBoundByIndex.map(\.label))")
        XCTAssertFalse(app.buttons["Remove from clinic"].exists, "Remove reached a pro")

        // Leave the seed as it was.
        lena.tap()
        expectation(for: NSPredicate(format: "label CONTAINS[c] 'came'"), evaluatedWith: lena)
        waitForExpectations(timeout: 15)
    }

    /// Today's row at a large text size just below the accessibility sizes
    /// (the largest of the standard seven, XXXL). With Court, Late cancel and
    /// Came beside it, the name was left one letter wide: a pro's screenshot
    /// of 2026-11-15 showed a hyphenated name as a column of letters. The
    /// controls now sit on the line under the name, so the name keeps the
    /// row's width.
    func testTodaysRowKeepsTheNameReadableAtLargeText() throws {
        try skipBeforeTodayDrillStarts()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        app.launch()
        signIn(as: pro)
        XCTAssertTrue(todayTab.appears(within: 10), "A pro has no Manage tab")
        openToday()
        let name = app.staticTexts["Lena Brooks"]
        XCTAssertTrue(name.appears(within: 20), "Lena is not listed")
        let came = app.buttons.matching(identifier: "pro.noShowToggle")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Lena Brooks'")).firstMatch
        XCTAssertTrue(came.appears(within: 10), "No Came / No-show control on Lena's row")
        keepScreenshot("2b Today's row at XXXL text")
        // The text's own width ("Lena Brooks" is about 115 points at XXXL);
        // squeezed by the controls it was 14.
        XCTAssertGreaterThan(name.frame.width, 60,
                             "Lena's name was squeezed to \(name.frame.width) points by the row's controls")
        XCTAssertGreaterThanOrEqual(came.frame.minY, name.frame.maxY - 1,
                                    "The controls are beside the name, not under it: name \(name.frame), Came \(came.frame)")
    }

    /// Players never see the tab; Tara's Manage is still hers.
    func testOnlyAProHasTheTodayTab() throws {
        try skipBeforeTodayDrillStarts()
        app.launch()
        signIn(as: member)
        XCTAssertTrue(app.tabBars.buttons["Profile"].appears(within: 10))
        XCTAssertFalse(app.tabBars.buttons["Manage"].appears(within: 4), "A member was given Manage")
        signOut()

        signIn(as: admin)
        XCTAssertTrue(app.tabBars.buttons["Manage"].appears(within: 10), "Tara lost Manage")

        // Her roster of the same clinic still has her controls. Came /
        // No-show is on every You're In! row once the clinic has started;
        // the Court menu is only before it ends (decision 0037: after, the
        // row is Came, Remove and Charge). The Today Drill runs 00:30 to
        // 01:30 New York, so which layout shows depends on the clock, and the
        // first version of this test failed at 19:11 for asking for a court
        // (2026-10-04).
        app.tabBars.buttons["Manage"].tap()
        let card = app.descendants(matching: .any).matching(identifier: "admin.clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Today Drill'")).firstMatch
        if !card.appears(within: 5) { app.tabBars.buttons["Manage"].tap() }
        XCTAssertTrue(card.appears(within: 20), "No Manage card for Today Drill")
        card.tap()
        // Came to No-show and back (decision 0012). The label is built from
        // the database row after the RPC returns.
        let noShow = app.buttons["admin.noShowToggle"].firstMatch
        XCTAssertTrue(noShow.appears(within: 20), "Tara's roster has no Came / No-show")
        for word in ["no-show", "came"] {
            noShow.tap()
            expectation(for: NSPredicate(format: "label CONTAINS[c] %@", word), evaluatedWith: noShow)
            waitForExpectations(timeout: 15)
        }
        keepScreenshot("3 Tara's roster of the same clinic")
    }

    // MARK: - helpers (mirrors AdminFlowUITests; kept local so each file reads alone)

    /// Came / No-show starts with the clinic, and the seed's Today Drill
    /// starts at 00:30 New York.
    private func skipBeforeTodayDrillStarts() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let now = cal.dateComponents([.hour, .minute], from: Date())
        try XCTSkipIf(now.hour == 0 && now.minute! < 30, "Today Drill has not started yet (00:30 New York)")
    }

    /// Spec 05 (20261210000005): on today's juniors class a pro taps Add
    /// Walk-In, types a child who is not in the app with the parent and a
    /// phone, and the child is on the class as a Walk-In, waiting for Tara.
    func testProAddsAWalkIn() throws {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let stack = ServiceRest(base: ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321", key: key)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let f = DateFormatter()
        f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let today = f.string(from: Date())
        let clean: () -> Void = {
            for s in (try? stack.ids("junior_sessions?title=eq.UI%20walk-in%20session")) ?? [] {
                try? stack.delete("junior_walkins?session_id=eq.\(s)")
                try? stack.delete("junior_dropins?session_id=eq.\(s)")
            }
            try? stack.delete("junior_sessions?title=eq.UI%20walk-in%20session")
        }
        clean()
        addTeardownBlock(clean)
        let program = try XCTUnwrap(try stack.ids("junior_programs?name=eq.Orange%20Dot").first, "No Orange Dot program")
        _ = try stack.insert("junior_sessions", [
            "program_id": program, "title": "UI walk-in session", "first_date": today, "last_date": today,
            "start_time": "00:00", "end_time": "23:59", "capacity": 8,
            "member_price_cents": 16000, "nonmember_price_cents": 18000,
            "dropin_member_price_cents": 2000, "dropin_nonmember_price_cents": 2500,
            "member_opens_at": "2026-01-01T13:00:00Z", "public_opens_at": "2026-01-02T17:00:00Z",
            "signup_open": true, "status": "published", "published_at": "2026-01-01T13:00:00Z"])

        app.launch()
        signIn(as: pro)
        XCTAssertTrue(todayTab.appears(within: 10), "A pro has no Manage tab")
        openToday()
        let add = app.buttons["pro.junior.addWalkin"]
        XCTAssertTrue(add.appears(within: 20), "No Add Walk-In on today's juniors class")
        // On the iPhone SE it sits behind the tab bar since each clinic got
        // Messages (1.1.5): a pro scrolls, so the test does (CI, 2027-01-01).
        for _ in 0..<3 where add.frame.maxY > app.frame.height - 120 { app.swipeUp(velocity: .slow) }
        keepScreenshot("1 today's juniors class, Add Walk-In")
        add.tap()
        XCTAssertTrue(app.navigationBars["Add Walk-In"].appears(within: 10), "The Add Walk-In sheet never opened")
        let addButton = app.buttons["pro.walkin.add"]
        XCTAssertFalse(addButton.isEnabled, "Add was on with nothing typed")
        for (field, text) in [("pro.walkin.first", "Zoe"), ("pro.walkin.last", "Walkin"),
                              ("pro.walkin.parent", "Pat Walkin"), ("pro.walkin.phone", "7045550199")] {
            let el = app.textFields[field]
            XCTAssertTrue(el.appears(within: 5), "No \(field)")
            el.tap()
            el.typeText(text)
        }
        keepScreenshot("2 the sheet, a child not in the app")
        XCTAssertTrue(addButton.isEnabled, "Add stayed off with both names, the parent and a phone")
        addButton.tap()
        XCTAssertTrue(app.staticTexts["Zoe Walkin"].appears(within: 20), "Zoe is not on the class after Add")
        let kinds = app.staticTexts.matching(identifier: "pro.junior.kind").allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(kinds.contains("Walk-In"), "Kinds were \(kinds)")
        keepScreenshot("3 Zoe on the class as a Walk-In")
        XCTAssertEqual(try stack.count("junior_walkins?child_first_name=eq.Zoe&child_last_name=eq.Walkin&player_id=is.null"), 1,
                       "the database agrees: one walk-in waiting for Tara")
    }

    /// A screenshot kept in the result bundle even when the test passes, so
    /// each step can be looked at afterwards (CLAUDE.md: UI changes are
    /// verified by screenshots read back, not by a green line alone).
    private func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private var todayTab: XCUIElement { app.tabBars.buttons["Manage"] }

    /// The iOS 26 simulator's tab bar drops a first tap now and then
    /// (2026-09-12), so tap once more before calling it a failure.
    private func openToday() {
        todayTab.tap()
        if !app.navigationBars["Manage"].appears(within: 5) {
            todayTab.tap()
        }
        XCTAssertTrue(app.navigationBars["Manage"].appears(within: 15), "The Manage tab never opened")
    }

    private func signIn(as email: String) {
        let emailField = app.textFields["auth.email"]
        XCTAssertTrue(emailField.appears(within: 20), "Sign-in screen never appeared")
        emailField.tap()
        emailField.typeText(email)
        let password = app.secureTextFields["auth.password"]
        password.tap()
        password.typeText(seedPassword)
        dismissSavePasswordSheetIfPresent()
        SignIn.submit(app)
        dismissSavePasswordSheetIfPresent()
        XCTAssertTrue(app.staticTexts["home.greeting"].appears(within: 25), "Home never appeared after sign-in")
        dismissSavePasswordSheetIfPresent()
    }

    private func signOut() {
        dismissSavePasswordSheetIfPresent()
        app.buttons["Profile"].tap()
        if !app.buttons["profile.signOut"].appears(within: 5) {
            app.buttons["Profile"].tap()
        }
        let out = app.buttons["profile.signOut"]
        XCTAssertTrue(out.appears(within: 15), "No sign-out control on Profile")
        // Profile is taller than the screen since My Children (decision 0061):
        // bring Sign Out up from under the floating tab bar before tapping it.
        for _ in 0..<3 where out.frame.maxY > app.frame.height - 120 { app.swipeUp() }
        out.tap()
        XCTAssertTrue(app.textFields["auth.email"].appears(within: 15))
    }

    private func dismissSavePasswordSheetIfPresent() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for source in [app!, springboard] {
            let notNow = source.buttons["Not Now"]
            if notNow.appears(within: SavePasswordSheet.wait(2)) { SavePasswordSheet.close(notNow); return }
        }
    }
}
