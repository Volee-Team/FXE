import XCTest
@testable import FXETennis

/// The adult waiver before the app (decision 0013), and Tara's exception of
/// 2026-12-09 (question 191): "They do not need to sign adult waiver unless
/// they play". Expected values from the rule, by hand.
@MainActor
final class WaiverWallTests: XCTestCase {
    private func due(_ accepted: Bool?, exempt: Bool = false, plays: Bool, asked: Bool = false) -> Bool {
        SessionStore.waiverWallDue(accepted: accepted, exempt: exempt, plays: plays, asked: asked)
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
}
