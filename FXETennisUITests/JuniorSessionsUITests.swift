//
//  JuniorSessionsUITests.swift
//  FXETennisUITests
//
//  Juniors phase 2 for parents (decision 0063), driven as a parent drives it:
//  Profile → My Children → the child → Sessions. Register for Session, ask
//  for drop-in dates on Junior Elite (Tara approves one, the parent cancels
//  the other), a Red Dot Drop In approved at once (decision 0070), Can't
//  Attend, and the card step with Tara's junior sentence. The cap (93) must
//  never appear on screen (hard rule 1).
//
//  Priya (priya@fxe.test, a non-member family) and her test child only. The
//  session, the waiver and the child are LOCAL TEST FIXTURES written as
//  service_role and removed in teardown; nothing here reaches hosted. Needs
//  TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY; skipped without it.
//

import XCTest

final class JuniorSessionsUITests: XCTestCase {
    private let parentEmail = "priya@fxe.test"
    private let parentAccount = "55555555-5555-5555-5555-555555555555"
    private let fixtureVersion = "uitest-sessions-1"
    private let childFirst = "Sessionkid"
    private let cap = 93

    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-UITestMode", "-AppleKeyboardsAutocorrection", "0"]
        app.launchEnvironment["UITEST_SIGNED_OUT"] = "1"
        for key in ["FXE_SUPABASE_URL", "FXE_SUPABASE_ANON_KEY"] {
            if let value = ProcessInfo.processInfo.environment[key] { app.launchEnvironment[key] = value }
        }
    }

    override func tearDown() {
        app = nil
        super.tearDown()
    }

    // MARK: - fixtures

    private struct Fixture { let stack: ServiceRest; let child: String; let session: String; let first: Date }

    /// A New York calendar date `days` from today, as "yyyy-MM-dd" and as a Date.
    private func nyDay(_ days: Int) -> (String, Date) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let d = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: Date()))!
        let f = DateFormatter()
        f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return (f.string(from: d), d)
    }

    private func fixture(signedUp: Bool = false, paymentsOn: Bool = false, card: Bool = true,
                         program programName: String = "Red Dot") throws -> Fixture {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let base = ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321"
        let stack = ServiceRest(base: base, key: key)
        // Inside Red Dot's "Ages 3-6" (4 or 5) every year this runs: a child
        // outside a program's ages does not see its sessions (decision 0065).
        let redDotBirthday = "\(Calendar(identifier: .gregorian).component(.year, from: Date()) - 5)-04-02"
        let clean: () -> Void = { [parentAccount, fixtureVersion] in
            try? stack.patch("app_settings?key=eq.payments_enabled", ["value": "false"])
            try? stack.patch("accounts?id=eq.\(parentAccount)", ["stripe_customer_id": nil, "card_last4": nil, "card_brand": nil])
            try? stack.delete("payments?account_id=eq.\(parentAccount)")
            for signup in (try? stack.ids("junior_session_signups?account_id=eq.\(parentAccount)")) ?? [] {
                try? stack.delete("junior_session_absences?signup_id=eq.\(signup)")
            }
            try? stack.delete("junior_dropins?account_id=eq.\(parentAccount)")
            try? stack.delete("junior_session_signups?account_id=eq.\(parentAccount)")
            try? stack.delete("junior_sessions?title=eq.UI%20test%20session")
            try? stack.delete("junior_waiver_acceptances?account_id=eq.\(parentAccount)")
            try? stack.delete("app_settings?key=eq.junior_waiver_version")
            try? stack.delete("players?account_id=eq.\(parentAccount)&kind=eq.junior")
            try? stack.delete("waivers?version=eq.\(fixtureVersion)")
        }
        clean()
        addTeardownBlock(clean)

        try post(stack, "waivers", ["version": fixtureVersion, "kind": "junior", "title": "Test junior waiver",
                                    "organizer": "Local test fixture", "body": "Local test text."])
        try stack.delete("app_settings?key=eq.junior_waiver_version")
        try post(stack, "app_settings", ["key": "junior_waiver_version", "value": fixtureVersion])
        let child = try stack.insert("players", ["account_id": parentAccount, "kind": "junior", "first_name": childFirst,
                                                 "last_name": "Raman", "date_of_birth": redDotBirthday])
        _ = try stack.insert("junior_waiver_acceptances", ["player_id": child, "account_id": parentAccount,
                                                           "version": fixtureVersion, "legal_name": "Priya Raman",
                                                           "email": parentEmail, "child_first_name": childFirst,
                                                           "child_last_name": "Raman", "child_date_of_birth": redDotBirthday])
        let program = try XCTUnwrap(try stack.ids("junior_programs?name=eq.\(programName.replacingOccurrences(of: " ", with: "%20"))").first,
                                    "No \(programName) program")
        let (first, firstDate) = nyDay(14), (last, _) = nyDay(35)
        let session = try stack.insert("junior_sessions", [
            "program_id": program, "title": "UI test session", "first_date": first, "last_date": last,
            "start_time": "16:00", "end_time": "17:00", "capacity": cap,
            "member_price_cents": 20000, "nonmember_price_cents": 24000,
            "dropin_member_price_cents": 2500, "dropin_nonmember_price_cents": 3000,
            "member_opens_at": "2026-01-01T13:00:00Z", "public_opens_at": "2026-01-02T17:00:00Z",
            "signup_open": true, "status": "published", "published_at": "2026-01-01T13:00:00Z"])
        if signedUp {
            _ = try stack.insert("junior_session_signups", ["session_id": session, "player_id": child,
                                                            "account_id": parentAccount, "status": "in", "source": "tara",
                                                            "was_member": false, "price_cents": 24000])
        }
        if paymentsOn { try stack.patch("app_settings?key=eq.payments_enabled", ["value": "true"]) }
        // Juniors always need a saved card (junior_require_card, question 183),
        // whatever payments_enabled says. A summary only: no Stripe here.
        if card {
            try stack.patch("accounts?id=eq.\(parentAccount)",
                            ["stripe_customer_id": "cus_uitest_sessions", "card_last4": "4242", "card_brand": "visa"])
        }
        return Fixture(stack: stack, child: child, session: session, first: firstDate)
    }

    /// One row into a table with no `id` column (insert() returns an id).
    private func post(_ stack: ServiceRest, _ table: String, _ fields: [String: Any]) throws {
        var request = URLRequest(url: URL(string: "\(stack.base)/rest/v1/\(table)")!)
        request.httpMethod = "POST"
        request.setValue(stack.key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(stack.key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: fields)
        let done = DispatchSemaphore(value: 0)
        var status = 0
        URLSession.shared.dataTask(with: request) { _, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode ?? 0; done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 20)
        guard (200..<300).contains(status) else { throw NSError(domain: "post \(table)", code: status) }
    }

    /// How many rows a filter matches, for a table with no `id` column.
    private func rows(_ stack: ServiceRest, _ path: String) throws -> Int {
        var request = URLRequest(url: URL(string: "\(stack.base)/rest/v1/\(path)")!)
        request.setValue(stack.key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(stack.key)", forHTTPHeaderField: "Authorization")
        let done = DispatchSemaphore(value: 0)
        var body = Data()
        URLSession.shared.dataTask(with: request) { data, _, _ in body = data ?? Data(); done.signal() }.resume()
        _ = done.wait(timeout: .now() + 20)
        return ((try JSONSerialization.jsonObject(with: body)) as? [Any])?.count ?? -1
    }

    // MARK: - the parent's path

    func testRegisterForSessionShowsPriceNeverTheCap() throws {
        let fx = try fixture()
        openChild()
        let card = sessionCard()
        XCTAssertTrue(card.staticTexts["session.prices"].label.contains("$240"), "Non-member price: '\(card.staticTexts["session.prices"].label)'")
        assertNoCap()
        let register = card.buttons["session.register"]
        XCTAssertTrue(scrollTo(register), "No Register for Session")
        register.tap()
        let yes = app.buttons.matching(identifier: "session.confirmRegister").firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 10), "No confirm before registering")
        yes.tap()
        XCTAssertTrue(app.descendants(matching: .any)["session.youreIn"].waitForExistence(timeout: 15), "No You're In! after registering")
        XCTAssertEqual(try fx.stack.ids("junior_session_signups?session_id=eq.\(fx.session)&player_id=eq.\(fx.child)&status=eq.in").count, 1,
                       "the database agrees: one sign-up")
        assertNoCap()
    }

    /// Decision 0073: Junior Elite needs Tara. The parent registers, reads her
    /// line with no You're In! and no second Register, takes it back, signs up
    /// again, and after her no reads that it wasn't approved.
    func testASignupThatWaitsIsCanceledAskedAgainAndDeclined() throws {
        let fx = try fixture(program: "Junior Elite")
        openChild()
        let card = sessionCard()
        func register() {
            let button = card.buttons["session.register"]
            XCTAssertTrue(scrollTo(button), "No Register for Session")
            button.tap()
            let yes = app.buttons.matching(identifier: "session.confirmRegister").firstMatch
            XCTAssertTrue(yes.waitForExistence(timeout: 10), "No confirm before registering")
            yes.tap()
        }
        let waiting = card.staticTexts["session.waiting"]
        let mine = "junior_session_signups?session_id=eq.\(fx.session)&player_id=eq.\(fx.child)"

        register()
        let shown = waiting.waitForExistence(timeout: 15)
        snap("1 waiting for Tara")
        XCTAssertTrue(shown, "No line from Tara after registering")
        XCTAssertEqual(waiting.label, "Tara will confirm your spot in the clinic momentarily.")
        XCTAssertFalse(app.descendants(matching: .any)["session.youreIn"].exists, "You're In! before Tara said yes")
        XCTAssertFalse(card.buttons["session.register"].exists, "Register is still offered while it waits")
        XCTAssertEqual(try fx.stack.ids(mine + "&status=eq.requested").count, 1)
        assertNoCap()

        let cancel = card.buttons["session.cancelSignup"]
        XCTAssertTrue(scrollTo(cancel)); cancel.tap()
        let yes = app.buttons.matching(identifier: "session.confirmCancelSignup").firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 10), "No confirm before canceling")
        snap("2 cancel, asked once more")
        yes.tap()
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 15), "Still waiting after Cancel")
        XCTAssertEqual(try fx.stack.ids(mine + "&status=eq.canceled").count, 1)

        register()
        XCTAssertTrue(waiting.waitForExistence(timeout: 15), "Could not sign up again after canceling")
        try fx.stack.patch(mine + "&status=eq.requested", ["status": "declined", "decided_at": "2026-12-27T18:00:00Z"])
        reopenChild()
        let no = app.staticTexts["session.declined"]
        XCTAssertTrue(scrollTo(no), "No line after Tara's no")
        snap("3 after her no")
        XCTAssertEqual(no.label, "\(childFirst)'s spot in Junior Elite wasn't approved.")
        XCTAssertFalse(card.buttons["session.register"].exists, "Register came back after her no")
    }

    func testDropinsAskedApprovedAndCanceled() throws {
        // Junior Elite needs Tara's approval, so both dates wait for her
        // (decision 0070: Red Dot's would be approved at once). Its ages are
        // blank, so the child sees it.
        let fx = try fixture(program: "Junior Elite")
        openChild()
        let card = sessionCard()
        XCTAssertTrue(scrollTo(card.staticTexts["session.dropinSpace"]), "Tara's space line is missing")
        XCTAssertEqual(card.staticTexts["session.dropinSpace"].label, "Drop-ins are only when there is space.")
        let dates = card.buttons.matching(identifier: "session.dropinDate")
        // Registering comes first: the days wait behind their button.
        let show = card.buttons["session.showDropins"]
        XCTAssertTrue(card.buttons["session.register"].waitForExistence(timeout: 10), "No Register for Session")
        XCTAssertFalse(dates.firstMatch.exists, "The days show beside Register for Session")
        XCTAssertTrue(scrollTo(show)); show.tap()
        let haveDates = dates.firstMatch.waitForExistence(timeout: 10)
        if !haveDates { snap("no dates to pick") }
        XCTAssertTrue(haveDates, "No dates to pick")
        XCTAssertTrue(scrollTo(dates.element(boundBy: 0))); dates.element(boundBy: 0).tap()
        XCTAssertTrue(scrollTo(dates.element(boundBy: 1))); dates.element(boundBy: 1).tap()
        let request = card.buttons["session.requestDropins"]
        XCTAssertTrue(scrollTo(request))
        XCTAssertEqual(request.label, "Request Drop-In")
        XCTAssertTrue(card.staticTexts["session.dropinConfirm"].exists, "Junior Elite lost \"Tara will confirm each date.\"")
        request.tap()
        let rows = app.descendants(matching: .any).matching(identifier: "session.dropinRow")
        let appeared = waitForCount(rows, 2, timeout: 15)
        snap("after Request Drop-In")
        XCTAssertTrue(appeared, "Two asked dates did not appear (rows: \(rows.count), notice: '\(card.staticTexts["session.notice"].exists ? card.staticTexts["session.notice"].label : "none")')")
        XCTAssertEqual(try fx.stack.ids("junior_dropins?session_id=eq.\(fx.session)&status=eq.requested").count, 2)

        // Tara approves the first (as her laptop does), the parent reloads.
        let first = try XCTUnwrap(try fx.stack.ids("junior_dropins?session_id=eq.\(fx.session)&order=class_date.asc").first)
        try fx.stack.patch("junior_dropins?id=eq.\(first)", ["status": "approved"])
        reopenChild()
        let chips = app.descendants(matching: .any).matching(identifier: "dropin.status")
        XCTAssertTrue(waitForCount(chips, 2, timeout: 15))
        XCTAssertTrue(chips.element(boundBy: 0).label.contains("Approved"), "First chip: '\(chips.element(boundBy: 0).label)'")
        XCTAssertTrue(chips.element(boundBy: 1).label.contains("Requested"), "Second chip: '\(chips.element(boundBy: 1).label)'")

        // The parent cancels the second, behind a confirm.
        let cancel = rows.element(boundBy: 1).buttons["session.cancelDropin"]
        XCTAssertTrue(scrollTo(cancel)); cancel.tap()
        let yes = app.buttons.matching(identifier: "session.confirmCancelDropin").firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 10), "No confirm before canceling")
        yes.tap()
        XCTAssertTrue(waitForLabel(chips.element(boundBy: 1), contains: "Canceled", timeout: 30), "The second date was not canceled")
        XCTAssertEqual(try fx.stack.ids("junior_dropins?session_id=eq.\(fx.session)&status=eq.canceled").count, 1)

        // Home, left before any of this, lists the one still on.
        let home = app.tabBars.buttons["Home"].exists ? app.tabBars.buttons["Home"] : app.buttons["Home"].firstMatch
        home.tap()
        let listed = app.buttons.matching(identifier: "bookings.row")
            .matching(NSPredicate(format: "label CONTAINS %@", "Junior Elite"))
        let one = waitForCount(listed, 1, timeout: 15)
        snap("Home after the cancel")
        XCTAssertTrue(one, "Home lists \(listed.count) Junior Elite drop-ins, not the one still on")
    }

    /// Decision 0070 (Tara, 2026-12-13): Red Dot needs no approval. The
    /// fixture's Red Dot session (cap 93, nobody on it) says Drop In with no
    /// "Tara will confirm each date.", and a date picked comes back Approved
    /// at once, in the app and in the database.
    func testRedDotDropInIsApprovedAtOnce() throws {
        let fx = try fixture()
        openChild()
        let card = sessionCard()
        XCTAssertTrue(scrollTo(card.staticTexts["session.dropinSpace"]), "Tara's space line is missing")
        XCTAssertFalse(card.staticTexts["session.dropinConfirm"].exists, "Red Dot shows Tara's confirm line")
        let dates = card.buttons.matching(identifier: "session.dropinDate")
        // Registering comes first: the days wait behind their button.
        let show = card.buttons["session.showDropins"]
        XCTAssertTrue(card.buttons["session.register"].waitForExistence(timeout: 10), "No Register for Session")
        XCTAssertFalse(dates.firstMatch.exists, "The days show beside Register for Session")
        XCTAssertTrue(scrollTo(show)); show.tap()
        XCTAssertTrue(dates.firstMatch.waitForExistence(timeout: 10), "No dates to pick")
        XCTAssertTrue(scrollTo(dates.element(boundBy: 0))); dates.element(boundBy: 0).tap()
        let dropIn = card.buttons["session.requestDropins"]
        XCTAssertTrue(scrollTo(dropIn))
        XCTAssertEqual(dropIn.label, "Drop In")
        dropIn.tap()
        let chips = app.descendants(matching: .any).matching(identifier: "dropin.status")
        let appeared = waitForCount(chips, 1, timeout: 15)
        snap("after Drop In")
        XCTAssertTrue(appeared, "The date did not appear")
        XCTAssertTrue(waitForLabel(chips.element(boundBy: 0), contains: "Approved", timeout: 15),
                      "The date is not Approved: '\(chips.element(boundBy: 0).label)'")
        XCTAssertFalse(card.staticTexts["session.dropinConfirm"].exists, "The confirm line came with an approved date")
        XCTAssertEqual(try fx.stack.ids("junior_dropins?session_id=eq.\(fx.session)&status=eq.approved").count, 1,
                       "the database agrees: approved when asked")
    }

    func testCantAttendIsRecorded() throws {
        let fx = try fixture(signedUp: true)
        openChild(listedOnHome: "Red Dot")
        let card = sessionCard()
        XCTAssertTrue(card.descendants(matching: .any)["session.youreIn"].exists, "Not shown as You're In!")
        XCTAssertFalse(card.buttons.matching(identifier: "session.dropinDate").firstMatch.exists, "A signed-up child was offered drop-ins")
        let cant = card.buttons["session.cantAttend"]
        let reached = scrollTo(cant)
        if !reached { snap("Can't Attend not reached") }
        XCTAssertTrue(reached, "Could not reach Can't Attend"); cant.tap()
        let yes = app.buttons.matching(identifier: "session.confirmCantAttend").firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 10), "No confirm before Can't Attend")
        yes.tap()
        XCTAssertTrue(app.descendants(matching: .any)["session.cantAttendReported"].waitForExistence(timeout: 15),
                      "The reported date did not show")
        let signup = try XCTUnwrap(try fx.stack.ids("junior_session_signups?session_id=eq.\(fx.session)&player_id=eq.\(fx.child)").first)
        XCTAssertEqual(try rows(fx.stack, "junior_session_absences?signup_id=eq.\(signup)&select=class_date"), 1,
                       "the database agrees: one date reported")
    }

    func testNoCardOpensTheCardStepWithTarasJuniorSentence() throws {
        _ = try fixture(paymentsOn: true, card: false)
        openChild()
        let register = sessionCard().buttons["session.register"]
        XCTAssertTrue(scrollTo(register)); register.tap()
        let yes = app.buttons.matching(identifier: "session.confirmRegister").firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 10)); yes.tap()
        let policy = app.staticTexts["card.policy"]
        XCTAssertTrue(policy.waitForExistence(timeout: 15), "Register without a card did not open the card step")
        XCTAssertEqual(policy.label, "Your card will be charged on the first day of your scheduled clinic(s) you have registered for")
    }

    // MARK: - helpers

    private func openChild(listedOnHome program: String? = nil) {
        app.launch()
        let email = app.textFields["auth.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 20), "Sign-in screen never appeared")
        email.tap(); email.typeText(parentEmail)
        let pw = app.secureTextFields["auth.password"]
        pw.tap(); pw.typeText("password")
        app.buttons["auth.submit"].tap()
        dismissSavePasswordSheetIfPresent()
        XCTAssertTrue(app.staticTexts["home.greeting"].waitForExistence(timeout: 20), "Home never appeared")
        if let program {
            // Tara, 2026-12-28: a parent's Home lists the children's clinics.
            let row = app.buttons.matching(identifier: "bookings.row")
                .matching(NSPredicate(format: "label CONTAINS %@", "\(childFirst), \(program)")).firstMatch
            let listed = row.waitForExistence(timeout: 15)
            snap("the children on Home")
            XCTAssertTrue(listed, "Home does not list \(childFirst) in \(program)")
        }
        reopenChild()
    }

    private func reopenChild() {
        let profileTab = app.tabBars.buttons["Profile"].exists ? app.tabBars.buttons["Profile"] : app.buttons["Profile"].firstMatch
        profileTab.tap()
        if !app.buttons["profile.signOut"].waitForExistence(timeout: 5) { profileTab.tap() }
        let link = app.buttons["profile.myChildren"]
        XCTAssertTrue(link.waitForExistence(timeout: 15), "Profile has no My Children")
        XCTAssertTrue(scrollTo(link)); link.tap()
        let row = app.buttons.matching(identifier: "children.row")
            .matching(NSPredicate(format: "label CONTAINS %@", childFirst)).firstMatch
        let found = row.waitForExistence(timeout: 15)
        if !found { snap("My Children without the child") }
        XCTAssertTrue(found, "The test child is not on My Children")
        row.tap()
    }

    private func sessionCard() -> XCUIElement {
        let card = app.descendants(matching: .any).matching(identifier: "session.card").firstMatch
        var tries = 0
        while !card.exists && tries < 8 { app.swipeUp(); tries += 1 }
        XCTAssertTrue(card.waitForExistence(timeout: 15), "No session on the child's page")
        return card
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    /// Hard rule 1: the cap is never on screen, in any element.
    private func assertNoCap() {
        let shown = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "\(cap)")).count
        XCTAssertEqual(shown, 0, "The cap (\(cap)) is on screen")
    }

    /// Scrolls toward the element, up or down as its frame says, gently: on
    /// the iPhone SE (CI's iOS 18 device) a full swipe up overshot the Can't
    /// Attend button to the bottom of the page and never came back (CI,
    /// 2026-12-03; the screenshot showed Programs and Remove child).
    @discardableResult
    private func scrollTo(_ element: XCUIElement) -> Bool {
        let window = app.windows.firstMatch.frame
        for _ in 0..<14 {
            if element.exists && element.isHittable { return true }
            if element.exists && element.frame.maxY < window.minY + window.height * 0.3 {
                app.swipeDown(velocity: .slow)
            } else {
                app.swipeUp(velocity: .slow)
            }
        }
        return element.exists && element.isHittable
    }

    private func waitForCount(_ query: XCUIElementQuery, _ n: Int, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline { if query.count == n { return true }; RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        return query.count == n
    }

    private func waitForLabel(_ element: XCUIElement, contains text: String, timeout: TimeInterval) -> Bool {
        let p = NSPredicate(format: "label CONTAINS %@", text)
        return XCTWaiter().wait(for: [expectation(for: p, evaluatedWith: element)], timeout: timeout) == .completed
    }

    private func dismissSavePasswordSheetIfPresent() {
        let notNow = app.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 2) { notNow.tap() }
    }
}
