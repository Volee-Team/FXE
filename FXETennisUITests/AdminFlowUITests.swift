//
//  AdminFlowUITests.swift
//  FXETennisUITests
//
//  Tara's side of the phone, walked against the local stack on a fresh seed.
//  Until 2026-09-02 every XCUITest was a player; the admin tab had none.
//
//  Ordering matters and is encoded in the names (XCTest runs alphabetically):
//  A puts Maria into a clinic and then runs it as Tara; C reads the directory;
//  D cancels the LAST clinic so nothing after it depends on that clinic.
//  Each test signs in on its own; none assumes another passed.
//

import XCTest

final class AdminFlowUITests: XCTestCase {
    private let admin = "tara@fxe.test"
    private let member = "maria@fxe.test"
    private let nonMember = "rob@fxe.test"
    /// Rated 2.5 in the seed (decision 0048).
    private let belowLevel = "gina@fxe.test"
    private let seedPassword = "password"
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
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

    // MARK: - A. run a clinic from the phone

    /// Maria registers for the members-only clinic (its public window has not
    /// opened, so a member lands in You're In! rather than the Player Pool —
    /// decision 0001); Tara opens that roster, gives her a court, sends the
    /// unpaid reminder, then marks her paid. Each step is asserted from the
    /// element's own accessibility label, which is built from the database
    /// row after the RPC returns, not from local state.
    func testAdminA_RunsAClinicFromThePhone() {
        app.launch()
        signIn(as: member)
        ensureRegistered(forClinicContaining: "Saturday Members")
        signOut()

        signIn(as: admin)
        openAdminClinic(containing: "Saturday Members")

        // Court: the menu is a button; its items are buttons too.
        let court = app.descendants(matching: .any).matching(identifier: "admin.court").firstMatch
        XCTAssertTrue(court.appears(within: 20),
                      "No court control on the roster row. Identifiers: \(app.descendants(matching: .any).allElementsBoundByIndex.compactMap { $0.identifier.isEmpty ? nil : $0.identifier }.prefix(40)) Texts: \(app.staticTexts.allElementsBoundByIndex.map(\.label).prefix(25))")
        court.tap()
        let court3 = app.buttons["Court 3"]
        XCTAssertTrue(court3.appears(within: 10), "Court menu did not open")
        court3.tap()
        let assigned = NSPredicate(format: "label CONTAINS[c] 'court 3'")
        expectation(for: assigned, evaluatedWith: court)
        waitForExpectations(timeout: 15)

        // Decision 0013 (Tara, 2026-09-21): "Everyone using the app has to input
        // a credit card." zelle_allowed is false, so neither the Paid toggle nor
        // the unpaid reminder is rendered. The code stays behind the setting
        // (hard rule 6); this is the assertion to invert if she turns it back on.
        XCTAssertFalse(app.buttons["admin.remindUnpaid"].appears(within: 3),
                       "Remind unpaid offered while the card is the only way to pay")
        XCTAssertFalse(app.buttons["admin.paidToggle"].firstMatch.exists,
                       "Paid toggle rendered while the card is the only way to pay")

        // Came / No-show only once the clinic has started; the round trip is
        // ProFlowUITests.testOnlyAProHasTheTodayTab, on a started clinic.
        XCTAssertFalse(app.buttons["admin.noShowToggle"].firstMatch.exists,
                       "Came / No-show offered on a clinic that has not started")
    }

    // MARK: - B. the Player Pool, Tara's hand-pick, and the answer

    /// Decision 0047 end to end. Tuesday's public window opened in the seed,
    /// so Rob, a non-member, lands on the Waitlist. (A member with room is
    /// You're In! since decision 0045, so this was Maria until 2026-10-31.)
    /// Tuesday is days away, so Tara's button reads Move In and puts him
    /// straight into You're In!, with no invitation to answer: Rob sees
    /// You're In! without tapping anything. On clinic day the same button
    /// invites (waitlist_move_in.sql; the seed's invitation in Maria's bell
    /// and the notification tests cover Accept).
    func testAdminB_MovesFromTheWaitlistBeforeClinicDay() {
        app.launch()
        signIn(as: nonMember)
        ensureRegistered(forClinicContaining: "Tuesday Ladies")
        // Decision 0064: on the Waitlist he sees his own place; the seed puts
        // nobody else on this one, so he is first.
        openClinicsTab()
        app.buttons.matching(identifier: "clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Tuesday Ladies'")).firstMatch.tap()
        let place = app.staticTexts["clinic.waitlistPosition"]
        XCTAssertTrue(place.appears(within: 20), "No Waitlist place on the clinic page")
        XCTAssertEqual(place.label, "You're #1 on the Waitlist")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        signOut()

        signIn(as: admin)
        openAdminClinic(containing: "Tuesday Ladies")
        let move = app.buttons["admin.invite"].firstMatch
        XCTAssertTrue(move.appears(within: 20), "Rob is not on the Waitlist to move in")
        XCTAssertTrue(move.label.hasPrefix("Move"), "Before clinic day the button should read Move In, not \(move.label)")
        move.tap()
        // He is in at once: no Response Needed row to cancel.
        XCTAssertTrue(move.waitForNonExistence(timeout: 15), "Rob is still on the Waitlist after Move In")
        XCTAssertFalse(app.buttons["admin.cancelInvite"].firstMatch.exists,
                       "Move In left an invitation; before clinic day it puts him straight in")
        signOut()

        signIn(as: nonMember)
        openClinicsTab()
        let card = app.buttons.matching(identifier: "clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Tuesday Ladies'")).firstMatch
        XCTAssertTrue(card.appears(within: 20), "No Clinics-tab card for Tuesday Ladies after Move In")
        card.tap()
        let chip = app.descendants(matching: .any).matching(identifier: "clinic.statusChip").firstMatch
        let isIn = NSPredicate(format: "label CONTAINS[c] \"you're in\"")
        expectation(for: isIn, evaluatedWith: chip)
        waitForExpectations(timeout: 20)
        XCTAssertFalse(app.buttons.matching(identifier: "clinic.primaryAction")
            .matching(NSPredicate(format: "label CONTAINS[c] 'accept'")).firstMatch.exists,
                       "Rob was asked to accept; before clinic day Tara's tap is enough")
    }

    // MARK: - C. the directory

    func testAdminC_DirectoryNoteRoundTrips() {
        app.launch()
        signIn(as: admin)
        // The iOS 26 tab bar drops a first tap now and then (openProfileTab,
        // openAdminClinic): on 2026-11-30 CI's snapshot still showed Home
        // selected, twice. Tap again if Manage did not open.
        let players = app.buttons["admin.players"]
        app.buttons["Manage"].tap()
        if !players.appears(within: 5) {
            app.buttons["Manage"].tap()
        }
        XCTAssertTrue(players.appears(within: 20), "No Players entry on Manage")
        players.tap()

        let search = app.textFields["admin.players.search"]
        XCTAssertTrue(search.appears(within: 10), "No search field on Players")
        search.tap()
        search.typeText("Mar")

        let row = app.descendants(matching: .any).matching(identifier: "admin.players.row").firstMatch
        XCTAssertTrue(row.appears(within: 15), "Search found nobody for 'Mar'")
        row.tap()

        // Tara, 2026-11-09: "would be great to have their cell number under
        // name". Maria's own account, so plain "Phone", with Text and Call.
        let phone = app.staticTexts["admin.player.phone"]
        XCTAssertTrue(phone.appears(within: 15), "No phone number on the player page")
        XCTAssertEqual(phone.label, "Phone: 704-555-0101")
        XCTAssertTrue(app.links["admin.player.text"].exists || app.buttons["admin.player.text"].exists, "No Text link")
        XCTAssertTrue(app.links["admin.player.call"].exists || app.buttons["admin.player.call"].exists, "No Call link")

        let note = app.textViews["admin.player.note"]
        XCTAssertTrue(note.appears(within: 10), "No note editor on the player page")
        let stamp = "XCUITest \(Int.random(in: 1000...9999))"
        note.tap()
        note.press(forDuration: 1.0)
        if app.menuItems["Select All"].appears(within: 2) { app.menuItems["Select All"].tap() }
        note.typeText(stamp)

        let save = app.buttons["admin.player.saveNote"]
        XCTAssertTrue(save.isEnabled, "Save stayed disabled after typing")
        save.tap()
        XCTAssertTrue(app.staticTexts["Saved."].appears(within: 15), "Note did not report saving")
    }

    // MARK: - D. cancel clinic, last, because it changes the list

    func testAdminD_CancelsAClinicWithConfirmation() {
        app.launch()
        signIn(as: admin)
        let cards = app.descendants(matching: .any).matching(identifier: "admin.clinic.card")
        // The same retry as openAdminClinic: the iOS 26 tab bar drops a first
        // tap now and then (this test failed exactly so on 2026-11-20).
        let manage = app.tabBars.buttons["Manage"].exists ? app.tabBars.buttons["Manage"] : app.buttons["Manage"].firstMatch
        manage.tap()
        if !cards.firstMatch.appears(within: 5) { manage.tap() }
        XCTAssertTrue(cards.firstMatch.appears(within: 20), "No clinics on Manage")
        let last = cards.element(boundBy: cards.count - 1)
        XCTAssertTrue(scrollUntilHittable(last), "Could not reach the last clinic card")
        last.tap()

        let more = app.buttons["admin.more"]
        XCTAssertTrue(more.appears(within: 10), "No More menu on a live clinic")
        more.tap()
        let cancelItem = app.buttons["Cancel clinic"].firstMatch
        XCTAssertTrue(cancelItem.appears(within: 10))
        cancelItem.tap()

        // The confirmation takes an optional message (Tara, 2026-11-23), then
        // reuses the same words for its button.
        // An alert's text field does not carry its identifier through, so it
        // is found as the alert's field (CI, 2026-11-27).
        let message = app.alerts.firstMatch.textFields.firstMatch
        XCTAssertTrue(message.appears(within: 10), "No message field on the cancel alert")
        message.tap()
        message.typeText("Courts are wet")
        let confirm = app.buttons["Cancel clinic"].firstMatch
        XCTAssertTrue(confirm.appears(within: 10), "No confirmation dialog")
        confirm.tap()

        // Back on the list, which reloaded. Since 2026-11-20 a canceled
        // clinic waits behind Show canceled, as on the laptop (Tara: "I can't
        // see the canceled coed 105 from my desktop, but I can see it on my
        // phone"). The switch is remembered on the device, so put it off
        // first whatever an earlier run left.
        let toggle = app.switches["admin.showCanceled"]
        XCTAssertTrue(toggle.appears(within: 20), "No Show canceled switch after cancel")
        XCTAssertTrue(scrollUntilHittable(toggle), "Could not reach Show canceled")
        func flip() { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap() }
        if (toggle.value as? String) == "1" { flip() }
        XCTAssertFalse(app.staticTexts["Canceled"].firstMatch.appears(within: 3),
                       "A canceled clinic showed with Show canceled off")
        flip()
        XCTAssertTrue(app.staticTexts["Canceled"].firstMatch.appears(within: 10),
                      "Show canceled did not bring back the Canceled chip")
        flip()  // leave it off, the default
    }

    // MARK: - C2. guests, the 105 rounds and the clinic's price, on the phone

    /// Decisions 0052 to 0054, on Tara's phone (1.0.3). The seed's Sunday
    /// Social is a 105 (category), ten days out, nobody in: she adds a guest
    /// (More > Add guest), the guest reads in You're In! with the Guest tag,
    /// she puts the guest on court 1 of round 1 from the roster picker, and
    /// she changes the member price. Named C2 so it runs before D, which
    /// cancels the last clinic on the list (this one).
    func testAdminC2_GuestRoundsAndPriceOnA105() {
        app.launch()
        signIn(as: admin)
        openAdminClinic(containing: "Sunday Social")

        let more = app.buttons["admin.more"]
        XCTAssertTrue(more.appears(within: 15), "No More menu on the 105")
        more.tap()
        let addGuest = app.buttons["Add guest"].firstMatch
        XCTAssertTrue(addGuest.appears(within: 10), "No Add guest in More")
        addGuest.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.appears(within: 10), "No Add a guest form")
        alert.textFields.element(boundBy: 0).typeText("Pat")
        alert.textFields.element(boundBy: 1).tap()
        alert.textFields.element(boundBy: 1).typeText("Visitor")
        // 2026-12-28: one tap was lost while the form was still settling over the
        // keyboard, and it stayed open with both names in it.
        alert.buttons["Add"].tap()
        if !alert.waitForNonExistence(timeout: 5) { alert.buttons["Add"].tap() }

        let guestRow = app.descendants(matching: .any).matching(identifier: "admin.guestRow").firstMatch
        XCTAssertTrue(guestRow.appears(within: 20), "The guest is not in You're In!")
        XCTAssertTrue(app.staticTexts["Pat Visitor"].exists, "The guest's name is not on the roster")
        XCTAssertTrue(app.staticTexts["admin.guestTag"].firstMatch.exists, "No Guest tag on the guest's row")

        // Round 1, court 1, the first spot: picked from the roster.
        let rounds = app.buttons["admin.rounds"]
        XCTAssertTrue(rounds.appears(within: 10), "No Rounds on a 105")
        rounds.tap()
        let pick = app.descendants(matching: .any).matching(identifier: "rounds.pick").firstMatch
        XCTAssertTrue(pick.appears(within: 15), "No pickers in Rounds")
        pick.tap()
        let pat = app.buttons["Pat Visitor (guest)"].firstMatch
        XCTAssertTrue(pat.appears(within: 10), "The guest is not in the roster picker")
        pat.tap()
        app.buttons["rounds.save"].tap()
        let summary = app.descendants(matching: .any).matching(identifier: "rounds.summary").firstMatch
        XCTAssertTrue(summary.appears(within: 20), "No rounds on the clinic page after Save")
        XCTAssertTrue(summary.label.contains("Court 1: Pat Visitor"), "The round reads \(summary.label)")

        // Her rate, any time (decision 0053).
        more.tap()
        let changePrice = app.buttons["Change price"].firstMatch
        XCTAssertTrue(changePrice.appears(within: 10), "No Change price in More")
        changePrice.tap()
        let priceAlert = app.alerts.firstMatch
        XCTAssertTrue(priceAlert.appears(within: 10), "No Change price form")
        let memberField = priceAlert.textFields.element(boundBy: 0)
        // Filled with today's price, as on the laptop: cleared, then typed.
        memberField.tap()
        memberField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "21")
        // The same lost tap as Add above: seen on the video of 2026-12-28, the
        // keyboard came back and slid the form up under the tap.
        priceAlert.buttons["Save"].tap()
        if !priceAlert.waitForNonExistence(timeout: 5) { priceAlert.buttons["Save"].tap() }
        let line = app.staticTexts["admin.priceLine"]
        let updated = NSPredicate(format: "label BEGINSWITH '$21 member'")
        expectation(for: updated, evaluatedWith: line)
        waitForExpectations(timeout: 20)
    }

    // MARK: - E. removing a player, from the same menu as the court

    /// A walk-up placed on the wrong clinic, or a player who told Tara in
    /// person. Behind a confirmation; the row is kept as canceled, never
    /// deleted (hard rule 4), so the count drops and nothing vanishes from
    /// the database.
    func testAdminE_RemovesAPlayerWithConfirmation() {
        app.launch()
        signIn(as: member)
        ensureRegistered(forClinicContaining: "Saturday Members")
        signOut()

        signIn(as: admin)
        openAdminClinic(containing: "Saturday Members")
        let court = app.descendants(matching: .any).matching(identifier: "admin.court").firstMatch
        XCTAssertTrue(court.appears(within: 20), "Maria is not on the roster")
        court.tap()
        let remove = app.buttons["Remove from clinic"]
        XCTAssertTrue(remove.appears(within: 10), "No Remove from clinic in the row menu")
        remove.tap()
        let confirm = app.buttons["Remove"]
        XCTAssertTrue(confirm.appears(within: 10), "No confirmation before removing a player")
        confirm.tap()

        // Nobody in, and no court control left to tap.
        XCTAssertTrue(app.staticTexts["Nobody is in yet."].appears(within: 20),
                      "Roster still shows someone in You're In! after Remove")
        XCTAssertFalse(court.exists, "The removed player's row is still on the roster")
    }

    /// Tara, 2026-11-23: tap a name on the roster to message that player, and
    /// see the message back before it goes. Maria on Saturday Members, as in
    /// E (this one runs first: "E2" sorts before "E_").
    func testAdminE2_MessagesAPlayerFromTheirNameAfterARecap() {
        app.launch()
        signIn(as: member)
        ensureRegistered(forClinicContaining: "Saturday Members")
        signOut()

        signIn(as: admin)
        openAdminClinic(containing: "Saturday Members")
        let name = app.buttons.matching(identifier: "admin.roster.name").firstMatch
        XCTAssertTrue(name.appears(within: 20), "Maria's name is not a button on the roster")
        name.tap()

        // The sheet opens on her, not on Everyone.
        let player = app.buttons["admin.messagePlayer"]
        XCTAssertTrue(player.appears(within: 10), "Message Players did not open on One player")
        XCTAssertTrue(player.label.contains("Maria Alvarez") || (player.value as? String ?? "").contains("Maria Alvarez"),
                      "The sheet chose '\(player.label)', not Maria")

        let body = app.textViews["admin.messageBody"]
        XCTAssertTrue(body.appears(within: 10))
        body.tap()
        body.typeText("See you Saturday")
        app.buttons["admin.sendMessage"].tap()

        // Nothing goes until she has read it back.
        let recap = app.alerts["Send this message?"]
        XCTAssertTrue(recap.appears(within: 10), "Send went without asking")
        XCTAssertTrue(recap.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "To Maria Alvarez")).firstMatch.exists,
                      "The recap does not name who gets it")
        XCTAssertTrue(recap.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "See you Saturday")).firstMatch.exists,
                      "The recap does not show the message")
        // The alert's Send, not the toolbar's (both are "Send" on iOS 26).
        recap.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(body.waitForNonExistence(timeout: 20), "The sheet stayed open after sending")
    }

    /// Out of the Player Pool (2026-09-28): the button, the same
    /// confirmation as You're In!'s Remove, and the row gone after it. The
    /// server sends her #6 from this path (tests/sql/notification_copy.sql).
    /// Rob, a non-member, on Thursday: a non-member always lands in the Pool,
    /// and no other test touches him there (his Tuesday Waitlist row is
    /// moved to You're In! by testAdminB, which is why that one is Tuesday and
    /// this one Thursday).
    func testAdminF_RemovesFromThePoolWithConfirmation() {
        app.launch()
        signIn(as: nonMember)
        ensureRegistered(forClinicContaining: "Thursday Morning")
        signOut()

        // Through Action Needed, not the clinic card (Tara, 2026-10-30: she
        // tapped "2 in the Player Pool" and nothing opened). The row names
        // the clinic it counts and opens it.
        signIn(as: admin)
        let manage = app.tabBars.buttons["Manage"].exists ? app.tabBars.buttons["Manage"] : app.buttons["Manage"].firstMatch
        manage.tap()
        // By its words: the box's own identifier covers the rows inside it.
        let waitlistRow = app.buttons
            .matching(NSPredicate(format: "label CONTAINS 'on the Waitlist, Thursday Morning'")).firstMatch
        if !waitlistRow.appears(within: 5) { manage.tap() }
        XCTAssertTrue(waitlistRow.appears(within: 20), "No Action Needed row for Thursday's Waitlist")
        waitlistRow.tap()
        let remove = app.buttons["Remove Rob Delgado from the Waitlist"]
        XCTAssertTrue(remove.appears(within: 20), "The Action Needed row did not open Thursday, or Rob has no Remove there")
        remove.tap()
        let confirm = app.buttons["Remove"]
        XCTAssertTrue(confirm.appears(within: 10), "No confirmation before removing from the Pool")
        confirm.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 20), "Rob is still on the Waitlist after Remove")
    }

    // MARK: - G. charge each person, remove one (decision 0037)

    /// Tara, 2026-10-02: "charge charge charge", a green button beside each
    /// name, and take someone off so they are never charged. From the rule:
    /// a clinic that ended yesterday with payments on; Maria (card) came and
    /// owes $18; Lena (card) was sick and is removed. One tap charges Maria
    /// and nobody else; Lena is removed with no fee; there is no Charge
    /// clinic in More. Needs the local service key, like the declined card.
    func testAdminG_ChargesEachPlayerAndRemovesOne() throws {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let stack = ServiceRest(base: ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321", key: key)
        let iso = ISO8601DateFormatter()
        let day: TimeInterval = 86_400
        let accounts = ["22222222-2222-2222-2222-222222222222", "88888888-8888-8888-8888-888888888888"]
        var clinic: String?
        addTeardownBlock {
            if let clinic {
                for reg in (try? stack.ids("registrations?clinic_id=eq.\(clinic)")) ?? [] {
                    try? stack.delete("payments?registration_id=eq.\(reg)")
                }
                try? stack.delete("registrations?clinic_id=eq.\(clinic)")
                try? stack.delete("clinics?id=eq.\(clinic)")
            }
            for a in accounts {
                try? stack.patch("accounts?id=eq.\(a)", ["stripe_customer_id": nil, "card_brand": nil, "card_last4": nil])
            }
            try? stack.patch("app_settings?key=eq.payments_enabled", ["value": "false"])
            try? stack.patch("app_settings?key=eq.payments_enabled_at", ["value": ""])
        }
        try stack.patch("app_settings?key=eq.payments_enabled", ["value": "true"])
        try stack.patch("app_settings?key=eq.payments_enabled_at", ["value": iso.string(from: Date().addingTimeInterval(-5 * day))])
        for a in accounts {
            try stack.patch("accounts?id=eq.\(a)", ["stripe_customer_id": "cus_uitest_each_\(a.prefix(4))", "card_brand": "visa", "card_last4": "4242"])
        }
        let ended = Date().addingTimeInterval(-day)
        clinic = try stack.insert("clinics", [
            "name": "UITest Charge Clinic", "audience": "coed", "category": "Clinic", "description": "ui test",
            "starts_at": iso.string(from: ended.addingTimeInterval(-3600)), "ends_at": iso.string(from: ended),
            "member_opens_at": iso.string(from: ended.addingTimeInterval(-7 * day)),
            "public_opens_at": iso.string(from: ended.addingTimeInterval(-6 * day)),
            "internal_capacity": 8, "status": "published", "duration_minutes": 60])
        let reg: (String) throws -> String = { player in
            try stack.insert("registrations", ["clinic_id": clinic!, "player_id": player, "status": "in", "source": "admin",
                                               "price_cents_charged": 1800, "was_member": true, "duration_minutes": 60])
        }
        let maria = try reg("a0000000-0000-0000-0000-000000000001")
        let lena = try reg("a0000000-0000-0000-0000-000000000007")

        app.launch()
        signIn(as: admin)
        openAdminClinic(containing: "UITest Charge")

        let chargeMaria = app.buttons["Charge Maria Alvarez $18"]
        XCTAssertTrue(chargeMaria.appears(within: 20),
                      "No Charge on Maria's row. Buttons: \(app.buttons.allElementsBoundByIndex.map(\.label).prefix(40))")
        XCTAssertTrue(app.buttons["Charge Lena Brooks $18"].exists, "No Charge on Lena's row")

        // Lena: Remove, confirmed. No fee, not late.
        let removeLena = app.buttons["Remove Lena Brooks"]
        XCTAssertTrue(scrollUntilHittable(removeLena), "No Remove on Lena's row")
        removeLena.tap()
        let confirm = app.buttons["Remove"]
        XCTAssertTrue(confirm.appears(within: 10), "No confirmation before removing")
        confirm.tap()
        XCTAssertTrue(app.buttons["Charge Lena Brooks $18"].waitForNonExistence(timeout: 20),
                      "Lena can still be charged after Remove")

        // Maria: one tap, no dialog. Her row stops offering a charge.
        XCTAssertTrue(scrollUntilHittable(chargeMaria))
        chargeMaria.tap()
        XCTAssertTrue(chargeMaria.waitForNonExistence(timeout: 30), "Maria's Charge is still there after the tap")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "admin.charged").firstMatch.appears(within: 10),
                      "Maria's row does not say Processing or Charged")

        // The database: one fee, Maria's; Lena canceled, not late, no fee.
        XCTAssertEqual(try stack.count("payments?registration_id=eq.\(maria)"), 1)
        XCTAssertEqual(try stack.count("payments?registration_id=eq.\(lena)"), 0)
        XCTAssertEqual(try stack.count("registrations?id=eq.\(lena)&status=eq.canceled&late_cancel=is.false"), 1)

        // No whole-clinic charge left in More. Last, so the open menu needs
        // no dismissing.
        app.buttons["admin.more"].tap()
        XCTAssertTrue(app.buttons["Cancel clinic"].appears(within: 10))
        XCTAssertFalse(app.buttons["Charge clinic"].exists, "Charge clinic is still in More")
    }

    // MARK: - H. the player's note for Tara (decision 0039)

    /// Tara, 2026-10-11: a private note at Register, her example in the box
    /// and "Only Tara sees this" under it. Ken, a member on Thursday (its
    /// public window is open, so he lands in the Player Pool), writes one and
    /// registers; the box keeps it on his page; Tara reads it on her roster.
    /// Ken because no other UI test registers him anywhere.
    func testAdminH_APlayersNoteReachesTara() {
        let note = "with Jane please"
        app.launch()
        signIn(as: "ken@fxe.test")
        openClinicsTab()
        let card = app.buttons.matching(identifier: "clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] 'Thursday Morning'")).firstMatch
        XCTAssertTrue(card.appears(within: 20), "No Clinics-tab card for Thursday Morning")
        card.tap()

        let box = app.descendants(matching: .any).matching(identifier: "clinic.note").firstMatch
        XCTAssertTrue(box.appears(within: 10), "No note box beside Register")
        XCTAssertEqual(app.staticTexts["clinic.noteCaption"].label, "Only Tara sees this")
        XCTAssertEqual(box.placeholderValue, "please put me on court with my friend Jane")
        box.tap()
        // Return is Done: it ends the note and the keyboard goes.
        box.typeText(note + "\n")

        let register = app.buttons["clinic.primaryAction"]
        XCTAssertTrue(register.appears(within: 10))
        XCTAssertEqual(register.label, "Register")
        register.tap()
        let changed = NSPredicate(format: "NOT (label CONTAINS[c] 'register')")
        expectation(for: changed, evaluatedWith: register)
        waitForExpectations(timeout: 20)
        // The box now shows what Tara has, read back from the server.
        XCTAssertEqual(box.value as? String, note, "The note is not on his page after Register")
        XCTAssertFalse(app.buttons["clinic.noteSave"].exists, "Save offered with nothing to save")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        signOut()

        signIn(as: admin)
        openAdminClinic(containing: "Thursday Morning")
        let onRoster = app.staticTexts["admin.playerNote"].firstMatch
        XCTAssertTrue(onRoster.appears(within: 20), "Tara's roster does not show Ken's note")
        XCTAssertEqual(onRoster.label, "“\(note)”")
    }

    // MARK: - I. a late cancellation: the red flag, Waive and Undo (decision 0040)

    /// Tara, 2026-10-12: a late cancel keeps the name on her list with a red
    /// "Late cancellation" (question 81), and she can waive the fee for a real
    /// emergency (question 106). Rob canceled late from a clinic that ended
    /// yesterday, payments on, a card on file: his row is flagged and offers
    /// Charge; Waive takes the Charge away and says Fee waived; Undo brings it
    /// back. Needs the local service key, like the declined card.
    func testAdminI_WaivesALateCancellationAndUndoes() throws {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let stack = ServiceRest(base: ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321", key: key)
        let iso = ISO8601DateFormatter()
        let day: TimeInterval = 86_400
        let rob = "44444444-4444-4444-4444-444444444444"
        var clinic: String?
        addTeardownBlock {
            if let clinic {
                for reg in (try? stack.ids("registrations?clinic_id=eq.\(clinic)")) ?? [] {
                    try? stack.delete("payments?registration_id=eq.\(reg)")
                }
                try? stack.delete("registrations?clinic_id=eq.\(clinic)")
                try? stack.delete("clinics?id=eq.\(clinic)")
            }
            try? stack.patch("accounts?id=eq.\(rob)", ["stripe_customer_id": nil, "card_brand": nil, "card_last4": nil])
            try? stack.patch("app_settings?key=eq.payments_enabled", ["value": "false"])
            try? stack.patch("app_settings?key=eq.payments_enabled_at", ["value": ""])
        }
        try stack.patch("app_settings?key=eq.payments_enabled", ["value": "true"])
        try stack.patch("app_settings?key=eq.payments_enabled_at", ["value": iso.string(from: Date().addingTimeInterval(-5 * day))])
        try stack.patch("accounts?id=eq.\(rob)", ["stripe_customer_id": "cus_uitest_waive", "card_brand": "visa", "card_last4": "4242"])
        let ended = Date().addingTimeInterval(-day)
        clinic = try stack.insert("clinics", [
            "name": "UITest Waive Clinic", "audience": "coed", "category": "Clinic", "description": "ui test",
            "starts_at": iso.string(from: ended.addingTimeInterval(-3600)), "ends_at": iso.string(from: ended),
            "member_opens_at": iso.string(from: ended.addingTimeInterval(-7 * day)),
            "public_opens_at": iso.string(from: ended.addingTimeInterval(-6 * day)),
            "internal_capacity": 8, "status": "published", "duration_minutes": 60])
        let reg = try stack.insert("registrations", [
            "clinic_id": clinic!, "player_id": "a0000000-0000-0000-0000-000000000003", "status": "canceled", "source": "self",
            "price_cents_charged": 2300, "was_member": false, "duration_minutes": 60, "late_cancel": true,
            "canceled_at": iso.string(from: ended.addingTimeInterval(-2 * 3600))])

        app.launch()
        signIn(as: admin)
        openAdminClinic(containing: "UITest Waive")

        let flag = app.descendants(matching: .any).matching(identifier: "admin.lateFlag").firstMatch
        XCTAssertTrue(flag.appears(within: 20), "No Late cancellation flag on Rob's row")
        XCTAssertTrue(flag.label.contains("Late cancellation"), "The flag says \(flag.label)")
        // And when (Tara, 2026-11-27: "can I see when or what time someone canceled").
        let when = app.staticTexts.matching(identifier: "admin.canceledAt").firstMatch
        XCTAssertTrue(when.appears(within: 10), "No cancel time on Rob's row")
        XCTAssertTrue(when.label.hasPrefix("Canceled "), "The cancel time reads '\(when.label)'")
        let charge = app.buttons["Charge Rob Delgado $23"]
        XCTAssertTrue(charge.appears(within: 10), "No Charge on Rob's late cancel")

        let waive = app.buttons["Waive Rob Delgado's fee"]
        XCTAssertTrue(scrollUntilHittable(waive), "No Waive on Rob's row")
        waive.tap()
        XCTAssertTrue(app.staticTexts["admin.feeWaived"].appears(within: 20), "No Fee waived after Waive")
        XCTAssertFalse(charge.exists, "Rob can still be charged after Waive")
        XCTAssertTrue(flag.exists, "The flag left the list with the fee")

        let undo = app.buttons["admin.unwaive"]
        XCTAssertTrue(scrollUntilHittable(undo), "No Undo beside Fee waived")
        undo.tap()
        XCTAssertTrue(charge.appears(within: 20), "Undo did not bring the Charge back")
        XCTAssertEqual(try stack.count("registrations?id=eq.\(reg)&fee_waived_at=is.null"), 1)
    }

    /// J. Tara has no player profile, so the player's clinic page offers her
    /// nothing to tap. Until 2026-10-13 it showed Register (and the note box)
    /// on a clinic open to her, and the tap did nothing at all: the server
    /// registers a player, and she has none. Tuesday's clinic is open to
    /// everyone in the seed, so before the fix this page carried Register.
    func testAdminJ_TheClinicPageOffersTaraNoDeadRegister() {
        app.launch()
        signIn(as: admin)
        openClinicsTab()
        let card = app.buttons.matching(identifier: "clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Tuesday")).firstMatch
        XCTAssertTrue(card.appears(within: 20), "No Clinics-tab card for Tuesday")
        card.tap()
        XCTAssertTrue(app.staticTexts["clinic.title"].appears(within: 15), "The clinic page never opened")
        // Give the page the same time a player's Register takes to appear.
        XCTAssertFalse(app.buttons["clinic.primaryAction"].appears(within: 8),
                       "The clinic page offered Tara a Register button that cannot work")
        XCTAssertFalse(app.descendants(matching: .any)["clinic.note"].exists, "The note box was offered to Tara")
    }

    // MARK: - K. level approval (decision 0048)

    /// Tara: a 2.5 asks before a 3.0+ clinic, she approves once, and from
    /// then on the player signs up normally. Gina is 2.5; "Tuesday Ladies
    /// 3.0+" is a 3.0 clinic by its name.
    func testAdminK_ABelowLevelPlayerAsksAndTaraApproves() {
        app.launch()
        signIn(as: belowLevel)
        openTuesdayLadies()
        let ask = app.buttons.matching(NSPredicate(format: "label == %@", "Request Approval for Ladies 3.0+")).firstMatch
        XCTAssertTrue(ask.appears(within: 15), "No Request Approval button for a 2.5 on a 3.0+ clinic")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@",
                      "You're currently rated 2.5. You can request approval from Tara to attend Ladies 3.0+ clinics. Once approved, you can sign up without requesting again.")).firstMatch.exists,
                      "Tara's sentence is not on the page")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label ==[c] 'Register'")).firstMatch.exists,
                       "A 2.5 was offered Register on a 3.0+ clinic")
        ask.tap()
        XCTAssertTrue(app.descendants(matching: .any)["clinic.levelRequested"].appears(within: 15),
                      "Asking did not show that the request was sent")
        signOut()

        signIn(as: admin)
        // The iOS 26 tab bar drops a first tap now and then (as in
        // openAdminClinic): CI, 2026-12-01, Manage tapped and no Approve in
        // 20 s, on iOS 26 only. Tap again if Manage did not open.
        let approve = app.buttons["admin.level.approve"].firstMatch
        app.buttons["Manage"].tap()
        if !approve.appears(within: 5) {
            app.buttons["Manage"].tap()
        }
        XCTAssertTrue(approve.appears(within: 20), "Gina's request is not in Action Needed")
        XCTAssertTrue(scrollUntilHittable(approve), "Could not reach Approve")
        approve.tap()
        XCTAssertTrue(approve.waitForNonExistence(timeout: 15), "The request stayed after Approve")
        signOut()

        signIn(as: belowLevel)
        openTuesdayLadies()
        let register = app.buttons.matching(NSPredicate(format: "label ==[c] 'Register'")).firstMatch
        XCTAssertTrue(register.appears(within: 15), "No Register after Tara approved")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Request Approval'")).firstMatch.exists,
                       "Still asked to request approval after Tara approved")
        app.navigationBars.buttons.firstMatch.tap()
        openProfileTab()
        XCTAssertTrue(app.staticTexts["Approved to attend: Ladies 3.0+"].appears(within: 15),
                      "The profile does not say Approved to attend: Ladies 3.0+")
    }

    // MARK: - K2. a drop-in request on her phone (decision 0063)

    /// A parent asked for a child to drop in to one session class; Tara sees
    /// it in Action Needed on her phone, as on her laptop, and approves it
    /// there. Dana's child and the session are made as service_role and
    /// removed after.
    func testAdminK2_ApprovesADropInFromThePhone() throws {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let stack = ServiceRest(base: ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321", key: key)
        let dana = "66666666-6666-6666-6666-666666666666"
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let f = DateFormatter()
        f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let classDate = f.string(from: cal.date(byAdding: .day, value: 14, to: Date())!)
        // Five every day of the year. "This year minus 5, March 3" was 4 from
        // January 1 to March 2, and the row below names the age (CI, 2027-01-01).
        let born = f.string(from: cal.date(byAdding: DateComponents(year: -5, month: -1), to: Date())!)
        let clean: () -> Void = {
            for s in (try? stack.ids("junior_sessions?title=eq.UI%20drop-in%20session")) ?? [] {
                try? stack.delete("junior_dropins?session_id=eq.\(s)")
            }
            try? stack.delete("junior_sessions?title=eq.UI%20drop-in%20session")
            for k in (try? stack.ids("players?account_id=eq.\(dana)&first_name=eq.Uidrop")) ?? [] {
                try? stack.delete("notifications?entity_id=eq.\(k)")
                try? stack.delete("players?id=eq.\(k)")
            }
            try? stack.patch("accounts?id=eq.\(dana)", ["account_type": "adult"])
        }
        clean()
        addTeardownBlock(clean)
        // Junior Elite needs Tara's approval, so a date asked for waits for
        // her (decision 0070: a Red Dot date with space is approved at once).
        let program = try XCTUnwrap(try stack.ids("junior_programs?name=eq.Junior%20Elite").first, "No Junior Elite program")
        let session = try stack.insert("junior_sessions", [
            "program_id": program, "title": "UI drop-in session", "first_date": classDate, "last_date": classDate,
            "start_time": "16:00", "end_time": "17:00", "capacity": 8,
            "member_price_cents": 16000, "nonmember_price_cents": 18000,
            "dropin_member_price_cents": 2000, "dropin_nonmember_price_cents": 2500,
            "member_opens_at": "2026-01-01T13:00:00Z", "public_opens_at": "2026-01-02T17:00:00Z",
            "status": "published", "published_at": "2026-01-01T13:00:00Z"])
        try stack.patch("accounts?id=eq.\(dana)", ["account_type": "both"])
        let kid = try stack.insert("players", ["account_id": dana, "kind": "junior", "first_name": "Uidrop",
                                               "last_name": "Okonkwo", "date_of_birth": born])
        _ = try stack.insert("junior_dropins", ["session_id": session, "player_id": kid, "account_id": dana,
                                                "class_date": classDate, "status": "requested", "was_member": true,
                                                "price_cents": 2000])
        // The alert the request sends her (junior_request_dropins).
        let tara = try XCTUnwrap(try stack.ids("accounts?email=eq.\(admin)").first, "No admin account")
        _ = try stack.insert("notifications", ["account_id": tara, "type": "dropin_request", "entity_type": "player",
                                               "entity_id": kid, "body": "Dana Okonkwo asked to drop Uidrop into Junior Elite."])

        app.launch()
        signIn(as: admin)
        let approve = app.buttons["admin.dropin.approve"].firstMatch

        // Issue #203: the alert in her bell opens Action Needed, where
        // Approve and Decline are.
        let bell = app.buttons["home.bell"]
        XCTAssertTrue(bell.appears(within: 20), "Home bell never appeared")
        bell.tap()
        let alert = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                     "notifications.row", "asked to drop Uidrop")).firstMatch
        XCTAssertTrue(alert.appears(within: 20), "The drop-in request is not in Tara's bell")
        alert.tap()
        XCTAssertTrue(approve.appears(within: 20), "The alert did not open Action Needed")
        keepScreenshot("0 Action Needed, from the alert")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["notifications.done"].appears(within: 10), "Back did not return to the bell")
        app.buttons["notifications.done"].tap()

        app.buttons["Manage"].tap()
        if !approve.appears(within: 5) {
            app.buttons["Manage"].tap()
        }
        XCTAssertTrue(approve.appears(within: 20), "Dana's drop-in request is not in Action Needed")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@",
                      "Uidrop Okonkwo (5) asked to drop in to Junior Elite on ")).firstMatch.exists,
                      "The row does not name the child, the age and the program")
        XCTAssertTrue(app.staticTexts["Parent: Dana Okonkwo"].exists, "The row does not name the parent")
        keepScreenshot("1 Action Needed, a drop-in request")
        XCTAssertTrue(scrollUntilHittable(approve), "Could not reach Approve")
        approve.tap()
        XCTAssertTrue(approve.waitForNonExistence(timeout: 15), "The request stayed after Approve")
        keepScreenshot("2 after Approve")
        XCTAssertEqual(try stack.count("junior_dropins?player_id=eq.\(kid)&status=eq.approved"), 1,
                       "the database agrees: Tara's Approve from her phone")

        // Tara, 2026-12-26: "I don't see juniors on my phone, only pc". The
        // same session under Juniors, with the child she just approved.
        let juniors = app.buttons["admin.juniors"]
        XCTAssertTrue(scrollUntilHittable(juniors), "Manage has no Juniors")
        juniors.tap()
        let card = app.buttons.matching(identifier: "admin.juniors.session")
            .matching(NSPredicate(format: "label CONTAINS %@", "UI drop-in session")).firstMatch
        XCTAssertTrue(card.appears(within: 20), "The session is not on her Juniors list")
        XCTAssertTrue(card.label.contains("0 signed up, 0 drop-ins waiting. Max 8."), "The card's counts: '\(card.label)'")
        XCTAssertTrue(scrollUntilHittable(card), "Could not reach the session")
        card.tap()
        let row = app.descendants(matching: .any).matching(identifier: "admin.junior.dropin").firstMatch
        XCTAssertTrue(row.appears(within: 20), "The drop-in is not on the session's page")
        XCTAssertTrue(row.staticTexts["Uidrop Okonkwo"].exists, "The drop-in does not name the child")
        XCTAssertTrue(row.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", ": Approved")).firstMatch.exists,
                      "The drop-in is not Approved")
        XCTAssertFalse(app.buttons["admin.junior.approve"].exists, "Approve is still offered")
        keepScreenshot("3 the session on her phone")
    }

    /// Decision 0073: two children signed up for a Junior Elite session with
    /// one place. The alert opens Action Needed; Approve puts the first in;
    /// Decline asks once more before the second is told no.
    func testAdminK3_AnswersSignupsFromThePhone() throws {
        guard let key = ProcessInfo.processInfo.environment["FXE_SUPABASE_SERVICE_KEY"], !key.isEmpty else {
            throw XCTSkip("Needs the local stack's service key (TEST_RUNNER_FXE_SUPABASE_SERVICE_KEY)")
        }
        let stack = ServiceRest(base: ProcessInfo.processInfo.environment["FXE_SUPABASE_URL"] ?? "http://localhost:54321", key: key)
        let dana = "66666666-6666-6666-6666-666666666666"
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let f = DateFormatter()
        f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let day = f.string(from: cal.date(byAdding: .day, value: 14, to: Date())!)
        let born = "\(cal.component(.year, from: Date()) - 10)-01-01"
        let clean: () -> Void = {
            for s in (try? stack.ids("junior_sessions?title=eq.UI%20signup%20session")) ?? [] {
                try? stack.delete("junior_session_signups?session_id=eq.\(s)")
            }
            try? stack.delete("junior_sessions?title=eq.UI%20signup%20session")
            for k in (try? stack.ids("players?account_id=eq.\(dana)&last_name=eq.Uisignup")) ?? [] {
                try? stack.delete("notifications?entity_id=eq.\(k)")
                try? stack.delete("players?id=eq.\(k)")
            }
            try? stack.patch("accounts?id=eq.\(dana)", ["account_type": "adult"])
        }
        clean()
        addTeardownBlock(clean)
        let program = try XCTUnwrap(try stack.ids("junior_programs?name=eq.Junior%20Elite").first, "No Junior Elite program")
        let session = try stack.insert("junior_sessions", [
            "program_id": program, "title": "UI signup session", "first_date": day, "last_date": day,
            "start_time": "16:00", "end_time": "17:00", "capacity": 1,
            "member_price_cents": 16000, "nonmember_price_cents": 18000,
            "dropin_member_price_cents": 2000, "dropin_nonmember_price_cents": 2500,
            "member_opens_at": "2026-01-01T13:00:00Z", "public_opens_at": "2026-01-02T17:00:00Z",
            "status": "published", "published_at": "2026-01-01T13:00:00Z"])
        try stack.patch("accounts?id=eq.\(dana)", ["account_type": "both"])
        var kids: [String] = []
        for (first, at) in [("Ann", "2026-12-01T12:00:00Z"), ("Bea", "2026-12-01T12:05:00Z")] {
            let kid = try stack.insert("players", ["account_id": dana, "kind": "junior", "first_name": first,
                                                   "last_name": "Uisignup", "date_of_birth": born])
            _ = try stack.insert("junior_session_signups", ["session_id": session, "player_id": kid, "account_id": dana,
                                                            "status": "requested", "source": "parent", "was_member": true,
                                                            "price_cents": 16000, "never_in": true, "signed_up_at": at])
            kids.append(kid)
        }
        let tara = try XCTUnwrap(try stack.ids("accounts?email=eq.\(admin)").first, "No admin account")
        _ = try stack.insert("notifications", ["account_id": tara, "type": "signup_request", "entity_type": "player",
                                               "entity_id": kids[0], "body": "Dana Okonkwo asked to sign up Ann for Junior Elite."])

        app.launch()
        signIn(as: admin)
        let bell = app.buttons["home.bell"]
        XCTAssertTrue(bell.waitForExistence(timeout: 20), "Home bell never appeared")
        bell.tap()
        let alert = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                     "notifications.row", "asked to sign up Ann")).firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 20), "The sign-up is not in Tara's bell")
        alert.tap()
        let approve = app.buttons.matching(identifier: "admin.signup.approve")
        XCTAssertTrue(approve.firstMatch.waitForExistence(timeout: 20), "The alert did not open Action Needed")
        keepScreenshot("1 two sign-ups waiting")
        XCTAssertEqual(approve.count, 2)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@",
                      "Ann Uisignup (", ") signed up for Junior Elite")).firstMatch.exists, "The row does not name the child and program")

        // Room for one: in at one tap.
        XCTAssertTrue(scrollUntilHittable(approve.firstMatch)); approve.firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Ann Uisignup (")).firstMatch
            .waitForNonExistence(timeout: 15), "Ann stayed after Approve")
        XCTAssertEqual(try stack.count("junior_session_signups?player_id=eq.\(kids[0])&status=eq.in"), 1)

        // Now it is full: Approve asks first, and answers nothing by itself.
        XCTAssertTrue(scrollUntilHittable(approve.firstMatch)); approve.firstMatch.tap()
        XCTAssertTrue(app.buttons["admin.signup.confirmApprove"].firstMatch.waitForExistence(timeout: 10),
                      "A full session did not ask before Approve")
        keepScreenshot("2 full, asked first")
        XCTAssertEqual(try stack.count("junior_session_signups?player_id=eq.\(kids[1])&status=eq.requested"), 1)
        // Outside the bubble and outside the bar, which a tap would open instead.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(app.buttons["admin.signup.confirmApprove"].firstMatch.waitForNonExistence(timeout: 10),
                      "The question did not close")

        let decline = app.buttons["admin.signup.decline"].firstMatch
        XCTAssertTrue(scrollUntilHittable(decline)); decline.tap()
        let really = app.buttons["admin.signup.confirmDecline"].firstMatch
        XCTAssertTrue(really.waitForExistence(timeout: 10), "Decline did not ask once more")
        keepScreenshot("3 decline, asked once more")
        really.tap()
        XCTAssertTrue(decline.waitForNonExistence(timeout: 15), "Bea stayed after Decline")
        XCTAssertEqual(try stack.count("junior_session_signups?player_id=eq.\(kids[1])&status=eq.declined"), 1)
    }

    // MARK: - L. private clinics (decision 0062)

    /// Tara, 2026-11-23: "private events/clinics and allow me to privately
    /// invite people to that clinic". She switches Tuesday's clinic to
    /// Private on its page: the page and her Manage card say Private. She
    /// switches it back, so nothing after depends on it.
    func testAdminL_PrivateSwitchAndChip() {
        app.launch()
        signIn(as: admin)
        openAdminClinic(containing: "Tuesday Ladies")

        let toggle = app.switches["admin.private"]
        XCTAssertTrue(toggle.appears(within: 15), "No Private switch on the clinic page")
        XCTAssertEqual(toggle.value as? String, "0", "A seeded clinic started private")
        func flip() { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap() }
        flip()
        // The chip is drawn from the clinic as the server returns it after the switch.
        XCTAssertTrue(app.descendants(matching: .any)["admin.clinic.private"].appears(within: 15),
                      "No Private chip on the page after switching it on")
        XCTAssertEqual(toggle.value as? String, "1")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let card = app.descendants(matching: .any).matching(identifier: "admin.clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "Tuesday Ladies", "Private")).firstMatch
        XCTAssertTrue(card.appears(within: 15), "The Manage card does not say Private")

        // Back off, and the chip goes.
        card.tap()
        XCTAssertTrue(toggle.appears(within: 15))
        flip()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.descendants(matching: .any)["admin.clinic.private"])
        waitForExpectations(timeout: 15)
        XCTAssertEqual(toggle.value as? String, "0")
    }

    // MARK: - M. message everyone (John, 2026-11-30)

    /// Players, Message everyone, the To menu on Non-members, a message, and
    /// Send reads it back with who and how many before anything goes. The
    /// number comes from admin_everyone_count; the server's rule is pinned
    /// by tests/sql/message_everyone.sql, so only its shape is asserted here.
    func testAdminM_MessagesEveryoneAfterARecap() {
        app.launch()
        signIn(as: admin)
        // The iOS 26 tab bar drops a first tap now and then: tap again.
        let manage = app.tabBars.buttons["Manage"].exists ? app.tabBars.buttons["Manage"] : app.buttons["Manage"].firstMatch
        manage.tap()
        let players = app.buttons["admin.players"]
        if !players.appears(within: 5) { manage.tap() }
        XCTAssertTrue(players.appears(within: 20), "No Players entry on Manage")
        XCTAssertTrue(scrollUntilHittable(players), "Could not reach Players")
        players.tap()

        let everyone = app.buttons["admin.players.messageEveryone"]
        XCTAssertTrue(everyone.appears(within: 15), "No Message everyone on Players")
        everyone.tap()

        let to = app.buttons["admin.everyone.audience"]
        XCTAssertTrue(to.appears(within: 10), "No To menu on Message everyone")
        XCTAssertTrue(to.label.contains("Everyone"), "The To menu starts on '\(to.label)', not Everyone")
        to.tap()
        let nonMembers = app.buttons["Non-members"].firstMatch
        XCTAssertTrue(nonMembers.appears(within: 5), "No Non-members in the To menu")
        nonMembers.tap()

        let body = app.textViews["admin.messageBody"]
        XCTAssertTrue(body.appears(within: 10))
        body.tap()
        body.typeText("Courts open late Sunday")
        app.buttons["admin.sendMessage"].tap()

        // Nothing goes until she has read it back, with who and how many.
        let recap = app.alerts["Send this message?"]
        XCTAssertTrue(recap.appears(within: 10), "Send went without asking")
        let who = recap.staticTexts.containing(NSPredicate(format: "label MATCHES %@", "(?s)To non-members \\(\\d+ people\\):.*")).firstMatch
        XCTAssertTrue(who.exists, "The recap does not say 'To non-members (N people):': \(recap.staticTexts.allElementsBoundByIndex.map(\.label))")
        XCTAssertTrue(recap.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Courts open late Sunday")).firstMatch.exists,
                      "The recap does not show the message")
        // The alert lists Send twice on iOS 26 (button and its label): the first.
        recap.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(body.waitForNonExistence(timeout: 20), "The sheet stayed open after sending")
    }

    // MARK: - N, O. put someone in, and when sign-up closes

    /// Someone asks Tara at the club: she puts Theo straight into Thursday
    /// from her phone, with no invitation to answer. She takes him out again,
    /// so nothing after depends on him.
    func testAdminN_AddsAPlayerFromThePhone() {
        app.launch()
        signIn(as: admin)
        openAdminClinic(containing: "Thursday Morning")
        let more = app.buttons["admin.more"]
        XCTAssertTrue(more.appears(within: 15), "No More on the clinic page")
        more.tap()
        let add = app.buttons["Add a Player"]
        XCTAssertTrue(add.appears(within: 10), "No Add a Player in More")
        add.tap()

        let search = app.textFields["admin.invite.search"]
        XCTAssertTrue(search.appears(within: 10), "Add a Player did not open")
        search.tap()
        search.typeText("Theo")
        let put = app.buttons["Put in clinic, Theo Grant"]
        XCTAssertTrue(put.appears(within: 15), "Theo was not found, or is on the clinic already")
        // It says which clinic, and only the button puts him in.
        XCTAssertTrue(app.descendants(matching: .any)["admin.invite.clinic"].label.contains("Thursday Morning"))
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Theo Grant'")).firstMatch.tap()
        XCTAssertTrue(put.isHittable, "A tap on his name put him in")
        put.tap()
        XCTAssertTrue(search.waitForNonExistence(timeout: 20), "The sheet stayed open after Put in clinic")

        // In at once: a court to give him, and no invitation waiting.
        let court = app.descendants(matching: .any).matching(identifier: "admin.court")
            .matching(NSPredicate(format: "label BEGINSWITH 'Theo Grant,'")).firstMatch
        XCTAssertTrue(court.appears(within: 20), "Theo is not in You're In!")
        XCTAssertFalse(app.buttons["admin.cancelInvite"].firstMatch.exists, "He was invited, not put in")

        XCTAssertTrue(scrollUntilHittable(court))
        court.tap()
        let remove = app.buttons["Remove from clinic"]
        XCTAssertTrue(remove.appears(within: 10))
        remove.tap()
        let confirm = app.buttons["Remove"]
        XCTAssertTrue(confirm.appears(within: 10))
        confirm.tap()
        XCTAssertTrue(court.waitForNonExistence(timeout: 20), "Theo is still in after Remove")
    }

    /// Tara closes Thursday's sign-up a day earlier, sees it on the page, and
    /// puts it back. The time of day stays as she left it.
    func testAdminO_ChangesWhenSignUpCloses() {
        app.launch()
        signIn(as: admin)
        openAdminClinic(containing: "Thursday Morning")
        let row = app.buttons["admin.closes"]
        XCTAssertTrue(row.appears(within: 15), "Her page does not say when sign-up closes")
        let before = row.label

        // The seed closes five days ahead, less three hours, by New York's calendar.
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let closes = Date().addingTimeInterval((5 * 24 - 3) * 3600)
        let dayBefore = newYork.date(byAdding: .day, value: -1, to: closes)!

        pickClose(dayBefore, from: closes, in: newYork, opening: row)
        let moved = NSPredicate(format: "label != %@", before)
        expectation(for: moved, evaluatedWith: row)
        waitForExpectations(timeout: 20)

        pickClose(closes, from: dayBefore, in: newYork, opening: row)
        let back = NSPredicate(format: "label == %@", before)
        expectation(for: back, evaluatedWith: row)
        waitForExpectations(timeout: 20)
    }

    /// Opens the sheet, taps the day on its calendar, and saves.
    private func pickClose(_ day: Date, from shown: Date, in calendar: Calendar, opening row: XCUIElement) {
        row.tap()
        let save = app.buttons["admin.closes.save"]
        XCTAssertTrue(save.appears(within: 10), "The Sign-up closes sheet did not open")
        if !calendar.isDate(day, equalTo: shown, toGranularity: .month) {
            app.buttons[day < shown ? "Previous Month" : "Next Month"].firstMatch.tap()
        }
        // "Tuesday, January 5", or "Today, Tuesday, January 5".
        let words = DateFormatter()
        words.locale = Locale(identifier: "en_US_POSIX")
        words.timeZone = calendar.timeZone
        words.dateFormat = "EEEE, MMMM d"
        let button = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", words.string(from: day))).firstMatch
        XCTAssertTrue(button.appears(within: 10), "No \(words.string(from: day)) on the calendar")
        button.tap()
        XCTAssertTrue(save.isEnabled, "Picking another day left nothing to save")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 20), "The sheet stayed open after Save")
    }

    private func openTuesdayLadies() {
        openClinicsTab()
        let card = app.buttons.matching(identifier: "clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Tuesday Ladies")).firstMatch
        XCTAssertTrue(card.appears(within: 20), "No Clinics-tab card for Tuesday Ladies")
        card.tap()
        // A tap that lands while the list is still settling after sign-in
        // opens nothing (seen once on the first run); tap again, as a person would.
        if !app.staticTexts["clinic.title"].appears(within: 5) { card.tap() }
        XCTAssertTrue(app.staticTexts["clinic.title"].appears(within: 15), "The clinic page never opened")
    }

    // MARK: - helpers (mirrors PlayerFlowUITests; kept local so each file reads alone)

    /// A screenshot kept in the result bundle even when the test passes, as
    /// ProFlowUITests keeps them, so each step can be looked at afterwards.
    private func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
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
        if !card.appears(within: 5) {
            tab.tap()
        }
        XCTAssertTrue(card.appears(within: 20), "Clinics tab never listed a clinic")
    }

    private func openProfileTab() {
        app.buttons["Profile"].tap()
        if !app.buttons["profile.signOut"].appears(within: 5) {
            app.buttons["Profile"].tap()
        }
        XCTAssertTrue(app.buttons["profile.signOut"].appears(within: 15), "Profile never opened")
    }

    private func signOut() {
        dismissSavePasswordSheetIfPresent()
        openProfileTab()
        let out = app.buttons["profile.signOut"]
        XCTAssertTrue(out.appears(within: 10), "No sign-out control on Profile")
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

    /// Register for the named clinic from the Clinics tab if not already in it. Idempotent
    /// across runs: a second run finds "Cancel" as the primary action and
    /// leaves it alone.
    private func ensureRegistered(forClinicContaining name: String) {
        openClinicsTab()
        let card = app.buttons.matching(identifier: "clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch
        XCTAssertTrue(card.appears(within: 20), "No Clinics-tab card for \(name)")
        card.tap()
        let action = app.buttons["clinic.primaryAction"]
        XCTAssertTrue(action.appears(within: 10))
        if action.label.localizedCaseInsensitiveContains("register") {
            action.tap()
            let changed = NSPredicate(format: "NOT (label CONTAINS[c] 'register')")
            expectation(for: changed, evaluatedWith: action)
            waitForExpectations(timeout: 20)
        }
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    private func openAdminClinic(containing name: String) {
        let card = app.descendants(matching: .any).matching(identifier: "admin.clinic.card")
            .matching(NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch
        // The iOS 26 tab bar drops a first tap now and then (the same retry as
        // openProfileTab): seen 2026-10-12, the recording stayed on Home and
        // the test blamed a missing clinic. Tap again if no card came up.
        let manage = app.tabBars.buttons["Manage"].exists ? app.tabBars.buttons["Manage"] : app.buttons["Manage"].firstMatch
        manage.tap()
        if !app.descendants(matching: .any).matching(identifier: "admin.clinic.card").firstMatch.appears(within: 5) {
            manage.tap()
        }
        // A past clinic sits under every upcoming one, and the list builds
        // only the rows on screen, so scroll down to it.
        var found = card.appears(within: 20)
        for _ in 0..<8 where !found {
            app.swipeUp()
            found = card.appears(within: 2)
        }
        XCTAssertTrue(found, "No Manage card for \(name)")
        XCTAssertTrue(scrollUntilHittable(card))
        card.tap()
        // Straight after the list loads, iOS 26 can show the press and still
        // not open the clinic (iPhone SE, 2026-12-31; docs/backlog.md). Tap
        // again only if the card is still there to be tapped.
        let end = Date().addingTimeInterval(3)
        while card.exists && card.isHittable {
            if Date() >= end { card.tap(); return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    /// Hittable AND wholly on screen, clear of the home indicator. "Hittable"
    /// alone passed for a Continue button whose top edge sat 8 points above
    /// the bottom of an iPhone 15 (iOS 17), and the tap landed on the home
    /// bar instead (2026-10-01). A person scrolls it fully into view; so do we.
    private func scrollUntilHittable(_ element: XCUIElement, maxSwipes: Int = 6) -> Bool {
        guard element.appears(within: 10) else { return false }
        let bottom = app.windows.firstMatch.frame.maxY - 40
        for _ in 0..<maxSwipes {
            if element.isHittable && element.frame.maxY <= bottom { return true }
            app.swipeUp()
        }
        return element.isHittable
    }
}
