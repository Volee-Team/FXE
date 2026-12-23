import Supabase
import XCTest
@testable import FXETennis

/// A refusal as PostgREST sends one of our `raise exception 'code'`.
func refusal(_ code: String) -> PostgrestError {
    PostgrestError(code: "P0001", message: code)
}

/// The words on Tara's and a pro's screens for a tap that failed.
final class ServerRefusalTests: XCTestCase {

    private func tara(_ code: String) -> String { ServerRefusal.line(for: refusal(code), ServerRefusal.tara) }

    /// A full clinic was blamed on her connection (audit A2).
    func testARefusalSaysItsReason() {
        XCTAssertEqual(tara("clinic_full"), "That clinic is full now.")
        XCTAssertEqual(tara("guest_already_added"), "That guest is already on this clinic.")
        XCTAssertEqual(tara("invalid_price"), "Enter a price above $0.")
        XCTAssertEqual(tara("already_paid"), "Already marked paid.")
        XCTAssertEqual(tara("not_this_week"), "That clinic isn't in your week anymore.")
        for code in ["invitation_already_answered", "not_in_pool", "request_not_pending", "not_in_clinic"] {
            XCTAssertEqual(tara(code), "That just changed. Here's the latest.", code)
        }
    }

    /// The connection is named only when nothing came back.
    func testOnlyNoAnswerBlamesTheConnection() {
        XCTAssertEqual(tara("some_new_code"), "That didn't go through.")
        XCTAssertEqual(ServerRefusal.saveLine(for: refusal("some_new_code")), "That didn't save.")
        XCTAssertEqual(ServerRefusal.line(for: URLError(.notConnectedToInternet), ServerRefusal.tara),
                       "Couldn't reach the server. Check your connection.")
        // The gateway's own 504 body carries no code: no answer from us.
        XCTAssertEqual(ServerRefusal.line(for: PostgrestError(message: "clinic_full"), ServerRefusal.tara),
                       "Couldn't reach the server. Check your connection.")
    }

    /// By the exact code: one that contains another is not it.
    func testACodeInsideAnotherIsNotIt() {
        XCTAssertEqual(ClinicFull.inviteError(refusal("junior_waiver_required"), name: "Ken"), "That didn't go through.")
        XCTAssertEqual(ClinicFull.inviteError(refusal("waiver_required"), name: "Ken"), "Ken hasn't signed the waiver yet.")
    }

    /// The list behind a page is told of a change unless it certainly was not made.
    func testOnlyALostAnswerMayHaveLanded() {
        XCTAssertTrue(ServerRefusal.mayHaveLanded(URLError(.timedOut)))
        XCTAssertTrue(ServerRefusal.mayHaveLanded(PostgrestError(message: "upstream timeout")))
        XCTAssertFalse(ServerRefusal.mayHaveLanded(refusal("invalid_price")))
        XCTAssertFalse(ServerRefusal.mayHaveLanded(URLError(.notConnectedToInternet)))
    }

    /// A message whose answer was lost may have gone to everyone; the line
    /// must not invite a second one. One that never left the phone did not.
    func testALostAnswerDoesNotSayTheMessageFailed() {
        let unsure = "The message may have been sent, but the server didn't answer."
        XCTAssertEqual(ServerRefusal.messageLine(for: URLError(.timedOut)), unsure)
        XCTAssertEqual(ServerRefusal.messageLine(for: URLError(.networkConnectionLost)), unsure)
        XCTAssertEqual(ServerRefusal.messageLine(for: PostgrestError(message: "upstream timeout")), unsure)
        XCTAssertEqual(ServerRefusal.messageLine(for: URLError(.notConnectedToInternet)),
                       "Couldn't reach the server. Check your connection.")
        XCTAssertEqual(ServerRefusal.messageLine(for: refusal("message_too_long")), "Keep the message under 2,000 characters.")
        XCTAssertEqual(ServerRefusal.messageLine(for: refusal("message_empty")), "The message didn't send.")
    }
}
