import XCTest
import Supabase
@testable import FXETennis

/// The adult waiver before the app (decision 0013), and Tara's exception of
/// 2026-12-09 (question 191): "They do not need to sign adult waiver unless
/// they play". Expected values from the rule, by hand.
@MainActor
final class WaiverWallTests: XCTestCase {
    private func due(_ accepted: Bool?, exempt: Bool = false, plays: Bool, asked: Bool = false, deferred: Bool = false) -> Bool {
        SessionStore.waiverWallDue(accepted: accepted, exempt: exempt, plays: plays, asked: asked, deferred: deferred)
    }

    /// John, 2026-12-10, "add not now": Not now opens the app unsigned; a
    /// refusal that needs the waiver asks again anyway.
    func testNotNowOpensTheApp() {
        XCTAssertFalse(due(false, plays: true, deferred: true))
    }

    /// A refusal asks over the page, never by replacing the app: the wall
    /// would lose the clinic page and the note typed on it.
    func testARefusalNeverPutsTheWallUp() {
        for deferred in [true, false] {
            XCTAssertFalse(due(false, plays: true, asked: true, deferred: deferred))
        }
    }

    func testNotNowThenARefusalThenNotNowAgainAndSignOut() async {
        let session = SessionStore()
        session.waiverAccepted = false
        session.activePlayer = player(rating: 3.5)
        XCTAssertTrue(session.waiverWallDue)
        session.deferWaiver()
        XCTAssertFalse(session.waiverWallDue, "Not now: the app")
        await session.reopen(.waiver)           // Register said waiver_required
        XCTAssertEqual(session.stepSheet, .waiver, "a refusal asks again, over the page")
        XCTAssertFalse(session.waiverWallDue)
        session.deferWaiver()
        XCTAssertNil(session.stepSheet, "and Not now works again")
        XCTAssertFalse(session.waiverWallDue)
        session.forgetIdentity()
        session.waiverAccepted = false
        session.activePlayer = player(rating: 3.5)
        XCTAssertTrue(session.waiverWallDue, "signed out: the next person is asked")
    }

    func testAPlayerSignsBeforeTheApp() {
        XCTAssertTrue(due(false, plays: true))
    }

    func testAParentWhoDoesNotPlayIsNotAsked() {
        XCTAssertFalse(due(false, plays: false))
    }

    /// Question 191: a parent who does not play has no waiver to sign, and a
    /// child's sign-up refused for a card needs the card step all the same.
    func testTheCardStepDoesNotWaitForAParentsOwnWaiver() {
        let session = SessionStore()
        session.account = Account(id: UUID(), firstName: "Pat", lastName: "Parent", email: nil, phone: nil,
                                  accountType: "adult", role: "player", cardBrand: nil, cardLast4: nil)
        session.activePlayer = player(rating: nil)
        session.waiverAccepted = false
        session.cardsRequired = true
        XCTAssertNil(session.stepSheet, "never unasked")
        session.cardAskRequested = true
        XCTAssertEqual(session.stepSheet, .card)
        session.closeCardStep()
        XCTAssertNil(session.stepSheet)
    }

    /// iOS refuses a sheet from a screen that is under one already.
    func testOnlyTheScreenOnTopShowsTheStep() async {
        let session = SessionStore()
        let app = UUID(), bell = UUID()
        session.stepHosts = [app, bell]
        await session.reopen(.waiver)
        XCTAssertNil(session.stepSheet(on: app))
        XCTAssertEqual(session.stepSheet(on: bell), .waiver)
        session.stepHosts = [app]
        XCTAssertEqual(session.stepSheet(on: app), .waiver, "the bell was closed")
    }

    /// Both asked for: the waiver, then the card.
    func testTheWaiverComesBeforeTheCard() async {
        let session = SessionStore()
        session.account = Account(id: UUID(), firstName: "Pat", lastName: "Parent", email: nil, phone: nil,
                                  accountType: "adult", role: "player", cardBrand: nil, cardLast4: nil)
        session.activePlayer = player(rating: 3.5)
        session.cardsRequired = true
        session.cardAskRequested = true
        await session.reopen(.waiver)
        XCTAssertEqual(session.stepSheet, .waiver)
        let before = session.stepsPassed
        session.waiverAccepted = true
        XCTAssertEqual(session.stepSheet, .card)
        XCTAssertGreaterThan(session.stepsPassed, before, "the page clears what it said")
    }

    func testSignedOrUnknownOrTaraNeverWalled() {
        XCTAssertFalse(due(true, plays: true))
        XCTAssertFalse(due(nil, plays: true))
        XCTAssertFalse(due(false, exempt: true, plays: true))
    }

    // MARK: - On the session itself, not just the rule

    private func player(rating: Double?) -> PlayerProfile {
        PlayerProfile(id: UUID(), kind: "adult", firstName: "Pat", lastName: "Parent",
                      dateOfBirth: nil, adultRating: rating, isMember: false, isActive: true, levelNote: nil)
    }

    func testTheSessionReadsPlayingFromTheRating() {
        let session = SessionStore()
        session.waiverAccepted = false
        session.activePlayer = player(rating: nil)
        XCTAssertFalse(session.waiverWallDue, "not playing: no wall")
        session.activePlayer = player(rating: 3.5)
        XCTAssertTrue(session.waiverWallDue, "a rating: the wall")
        // Unknown profile (a load that failed): the wall, as before.
        session.activePlayer = nil
        XCTAssertTrue(session.waiverWallDue)
    }

    func testARefusalOpensItAndSignOutForgetsIt() async {
        let session = SessionStore()
        session.waiverAccepted = false
        session.activePlayer = player(rating: nil)
        await session.reopen(.waiver)          // register_for_clinic said waiver_required
        XCTAssertEqual(session.stepSheet, .waiver)
        // Signed out: the next person on this phone is not asked by it.
        session.forgetIdentity()
        session.waiverAccepted = false
        session.activePlayer = player(rating: nil)
        XCTAssertNil(session.stepSheet)
        XCTAssertFalse(session.waiverWallDue)
    }

    func testSigningClearsTheAsk() async {
        let session = SessionStore()
        session.waiverAccepted = false
        session.activePlayer = player(rating: nil)
        await session.reopen(.waiver)
        session.waiverAccepted = true
        session.waiverAccepted = false          // a new waiver version later
        XCTAssertNil(session.stepSheet, "the earlier ask does not linger")
    }

    // MARK: - signing, the adult's and the child's

    func testARefusedSignatureSaysWhy() {
        func line(_ code: String) -> String? { WaiverForm.line(for: PostgrestError(code: "P0001", message: code)) }
        XCTAssertEqual(line("waiver_version_stale"), "The waiver was updated. Read it again and sign.")
        XCTAssertEqual(line("legal_name_required"), "Type your first and last name.")
        XCTAssertEqual(line("not_your_child"), "Couldn't find this child on your account.")
        XCTAssertEqual(line("something_else"), "Couldn't save your signature.")
        XCTAssertEqual(WaiverForm.line(for: URLError(.timedOut)), "Couldn't reach the server. Check your connection.")
        XCTAssertNil(WaiverForm.line(for: CancellationError()))
    }
}
