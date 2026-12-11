import XCTest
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
    func testNotNowOpensTheAppAndARefusalStillAsks() {
        XCTAssertFalse(due(false, plays: true, deferred: true))
        XCTAssertTrue(due(false, plays: true, asked: true, deferred: true))
    }

    func testNotNowThenARefusalThenNotNowAgainAndSignOut() async {
        let session = SessionStore()
        session.waiverAccepted = false
        session.activePlayer = player(rating: 3.5)
        XCTAssertTrue(session.waiverWallDue)
        session.deferWaiver()
        XCTAssertFalse(session.waiverWallDue, "Not now: the app")
        await session.reopen(.waiver)           // Register said waiver_required
        XCTAssertTrue(session.waiverWallDue, "a refusal asks again")
        session.deferWaiver()
        XCTAssertFalse(session.waiverWallDue, "and Not now works again")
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

    /// Registering for a clinic themselves is refused (waiver_required), and
    /// then the waiver opens.
    func testAParentWhoRegistersIsAskedThen() {
        XCTAssertTrue(due(false, plays: false, asked: true))
    }

    func testSignedOrUnknownOrTaraNeverWalled() {
        XCTAssertFalse(due(true, plays: true))
        XCTAssertFalse(due(nil, plays: true))
        XCTAssertFalse(due(false, exempt: true, plays: true))
    }

    // MARK: - On the session itself, not just the rule

    private func player(rating: Double?) -> PlayerProfile {
        PlayerProfile(id: UUID(), accountId: UUID(), kind: "adult", firstName: "Pat", lastName: "Parent",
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
        XCTAssertTrue(session.waiverWallDue)
        // Signed out: the next person on this phone is not walled by it.
        session.forgetIdentity()
        session.waiverAccepted = false
        session.activePlayer = player(rating: nil)
        XCTAssertFalse(session.waiverWallDue)
    }

    func testSigningClearsTheAsk() async {
        let session = SessionStore()
        session.waiverAccepted = false
        session.activePlayer = player(rating: nil)
        await session.reopen(.waiver)
        session.waiverAccepted = true
        session.waiverAccepted = false          // a new waiver version later
        XCTAssertFalse(session.waiverWallDue, "the earlier ask does not linger")
    }
}
