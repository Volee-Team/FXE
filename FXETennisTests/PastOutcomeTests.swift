import XCTest
import Supabase
@testable import FXETennis

/// What Past says (audit 2026-10-12): a clinic Tara canceled says Canceled
/// whatever the player held; otherwise played, no-show, or canceled (late).
final class PastOutcomeTests: XCTestCase {
    private func row(_ status: RegistrationStatus, noShow: Bool = false, late: Bool = false,
                     cents: Int? = 1800, clinicCanceled: Bool? = false) -> PastClinic {
        PastClinic(registrationId: UUID(), clinicId: UUID(), name: "Ladies 3.0+", startsAt: Date(), endsAt: Date(),
                   durationMinutes: 60, category: nil, status: status, noShow: noShow, lateCancel: late,
                   priceCentsCharged: cents, paid: false, clinicCanceled: clinicCanceled)
    }

    func testPlayed() {
        XCTAssertEqual(row(.in_).outcome, "Played, $18")
        XCTAssertTrue(row(.in_).outcomeIsPlayed)
    }

    func testAClinicTaraCanceledIsNotPlayed() {
        XCTAssertEqual(row(.in_, clinicCanceled: true).outcome, "Canceled")
        XCTAssertFalse(row(.in_, clinicCanceled: true).outcomeIsPlayed)
    }

    func testNoShowAndCancels() {
        XCTAssertEqual(row(.in_, noShow: true).outcome, "No-show")
        XCTAssertEqual(row(.canceled, late: true).outcome, "Canceled late")
        XCTAssertEqual(row(.canceled).outcome, "Canceled")
        XCTAssertFalse(row(.canceled, late: true).outcomeIsPlayed)
    }

    func testAnOlderServerStillReadsAsBefore() {
        XCTAssertEqual(row(.in_, clinicCanceled: nil).outcome, "Played, $18")
    }
}

/// Refusals that are not races say what happened (audit 2026-10-12).
final class RefusalWordsTests: XCTestCase {
    private func notice(_ message: String) -> String? {
        ClinicDetailModel.outcome(for: PostgrestError(code: "P0001", message: message)).notice
    }

    func testNotOpenYet() { XCTAssertEqual(notice("registration_not_open"), "Registration isn't open yet.") }
    func testFull() { XCTAssertEqual(notice("clinic_full"), "That clinic is full now.") }
    func testStarted() { XCTAssertEqual(notice("clinic_already_started"), "Registration has closed for this clinic.") }
    func testGone() { XCTAssertEqual(notice("clinic_not_found"), "That just changed. Here's the latest.") }
    /// Canceling or leaving twice: nobody took a seat.
    func testASecondCancelIsNotARace() {
        XCTAssertEqual(notice("already_canceled"), "That just changed. Here's the latest.")
        XCTAssertEqual(notice("not_in_pool"), "That just changed. Here's the latest.")
    }
    func testARealRaceStillSaysSo() {
        XCTAssertEqual(notice("invitation_no_longer_available"), "Sorry, someone beat you to the punch. Here's the latest!")
    }
    /// A code is a whole word: found inside a longer one it answers for the
    /// wrong refusal ("name_required" told a parent signing the waiver to add
    /// the child's name, 2026-12-28).
    func testACodeInsideALongerOneIsNotThatCode() {
        let refusal = String(describing: PostgrestError(code: "P0001", message: "legal_name_required"))
        XCTAssertTrue(refusal.says("legal_name_required"))
        XCTAssertFalse(refusal.says("name_required"))
        XCTAssertFalse(refusal.says("legal_name"))
        XCTAssertNil(JuniorCopy.refusalLine(in: refusal))
        // Both waivers still open the waiver.
        for code in ["waiver_required", "junior_waiver_required"] {
            XCTAssertEqual(ClinicDetailModel.outcome(for: PostgrestError(code: "P0001", message: code)).reopens, .waiver, code)
        }
    }
    func testAskingTwiceIsNotAnError() {
        XCTAssertTrue(ClinicDetailModel.isAlreadyAsked(PostgrestError(code: "23505", message: "duplicate key value violates unique constraint")))
        XCTAssertFalse(ClinicDetailModel.isAlreadyAsked(PostgrestError(code: "P0001", message: "clinic_full")))
    }
}
