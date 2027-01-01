import XCTest
import Supabase
@testable import FXETennis

/// Tara, 2026-11-06, item 5: "clinic is 25/25. I invite someone, a message
/// comes up that says 'are you sure you want to invite ___ your clinic is
/// full.'" Expected values from her sentence, by hand.
final class ClinicFullTests: XCTestCase {
    func testFullAtCapacityNotBefore() {
        XCTAssertTrue(ClinicFull.isFull(inCount: 25, capacity: 25))
        XCTAssertTrue(ClinicFull.isFull(inCount: 26, capacity: 25))
        XCTAssertFalse(ClinicFull.isFull(inCount: 24, capacity: 25))
        XCTAssertFalse(ClinicFull.isFull(inCount: 40, capacity: nil), "No capacity is no limit")
    }

    func testTheQuestionNamesThePlayerAndTheCount() {
        XCTAssertEqual(ClinicFull.question(.invite, name: "Jane Doe", inCount: 25, capacity: 25),
                       "Are you sure you want to invite Jane Doe? Your clinic is full (25/25).")
        XCTAssertEqual(ClinicFull.question(.moveIn, name: "Jane Doe", inCount: 26, capacity: 25),
                       "Are you sure you want to move Jane Doe in? Your clinic is full (26/25).")
        // Add guest, and Put in clinic on Add a Player.
        XCTAssertEqual(ClinicFull.question(.add, name: "Jane Doe", inCount: 25, capacity: 25),
                       "Are you sure you want to add Jane Doe? Your clinic is full (25/25).")
    }

    /// Decision 0072: Put them in, when it is the server that says full.
    func testTheServersFullBecomesTheSameQuestion() {
        func full(_ hint: String?) -> PostgrestError { PostgrestError(detail: nil, hint: hint, code: "P0001", message: "clinic_full") }
        XCTAssertEqual(ClinicFull.question(.add, name: "Jane Doe", refusal: full("12/12")),
                       "Are you sure you want to add Jane Doe? Your clinic is full (12/12).")
        XCTAssertNil(ClinicFull.question(.add, name: "x", refusal: full(nil)), "a server from before cannot be told yes")
        XCTAssertNil(ClinicFull.question(.add, name: "x", refusal: refusal("clinic_ended")))
        XCTAssertNil(ClinicFull.question(.add, name: "x", refusal: URLError(.timedOut)))
    }

    func testInviteRefusalsInWords() {
        XCTAssertEqual(ClinicFull.inviteError(refusal("already_registered"), name: "Ken Whitfield"),
                       "Ken Whitfield is already on this clinic.")
        XCTAssertEqual(ClinicFull.inviteError(refusal("clinic_not_published"), name: "x"), "Publish the clinic first.")
        XCTAssertEqual(ClinicFull.inviteError(refusal("waiver_required"), name: "Theo Grant"),
                       "Theo Grant hasn't signed the waiver yet.")
        XCTAssertEqual(ClinicFull.inviteError(URLError(.timedOut), name: "x"),
                       "Couldn't reach the server. Check your connection.")
    }
}
