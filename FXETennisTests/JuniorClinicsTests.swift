//
//  JuniorClinicsTests.swift
//  FXETennisTests
//
//  A child's juniors clinic card (launch checklist J8, decision 0063 §5).
//  Expected values from the rule, worked out by hand, never read off the
//  function: an Elite day registers like an adult clinic for the child.
//    - a canceled or started clinic offers nothing;
//    - the child's own live registration decides: You're In! cancels, the
//      Waitlist leaves, Response Needed answers;
//    - then Tara's approval if the program needs it, then the opening, then
//      the close, then Register;
//

import XCTest
@testable import FXETennis

final class JuniorClinicsTests: XCTestCase {

    private func utc(_ iso: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)!
    }

    // Monday 2026-12-14, 4:00 to 5:30 PM New York = 21:00 to 22:30 UTC (EST).
    private func json(status: String = "published", needsApproval: Bool = true, approval: String? = "approved",
                      opens: String = "2026-12-10T13:00:00+00:00", closes: String = "2026-12-14T18:00:00+00:00",
                      reg: String? = nil) -> String {
        """
        {"clinic_id":"11111111-0000-0000-0000-000000000001","name":"Elite Monday",
         "program_id":"22222222-0000-0000-0000-000000000002","program_name":"Elite","description":null,
         "starts_at":"2026-12-14T21:00:00+00:00","ends_at":"2026-12-14T22:30:00+00:00","duration_minutes":90,
         "clinic_status":"\(status)","price_cents":2500,"opens_at":"\(opens)","closes_at":"\(closes)",
         "needs_approval":\(needsApproval),"approval_status":\(approval.map { "\"\($0)\"" } ?? "null"),
         "registration_id":\(reg == nil ? "null" : "\"33333333-0000-0000-0000-000000000003\""),
         "registration_status":\(reg.map { "\"\($0)\"" } ?? "null")}
        """
    }

    private func clinic(_ s: String) throws -> JuniorClinic {
        try JSONDecoder().decode(JuniorClinic.self, from: Data(s.utf8))
    }

    private let before = ISO8601DateFormatter().date(from: "2026-12-12T15:00:00Z")!

    func testDecodesWhatTheServerSends() throws {
        let c = try clinic(json())
        XCTAssertEqual(c.programName, "Elite")
        XCTAssertEqual(c.startsAt, utc("2026-12-14T21:00:00Z"))
        XCTAssertEqual(c.priceCents, 2500)
        XCTAssertNil(c.registrationStatus)
    }

    func testRegisterWhenOpenApprovedAndNotClosed() throws {
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json()), now: before), .register)
    }

    func testApprovalComesFirstWhenTheProgramNeedsIt() throws {
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json(approval: nil)), now: before), .askApproval)
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json(approval: "requested")), now: before), .askApproval)
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json(needsApproval: false, approval: nil)), now: before), .register)
    }

    func testBeforeTheOpeningSaysWhen() throws {
        let early = utc("2026-12-10T12:59:00Z")
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json()), now: early), .opens(utc("2026-12-10T13:00:00Z")))
    }

    func testAfterTheCloseAndBeforeTheStartIsClosed() throws {
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json()), now: utc("2026-12-14T19:00:00Z")), .closed)
    }

    func testTheChildsOwnRegistrationDecides() throws {
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json(reg: "in")), now: before), .cancel)
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json(reg: "pool")), now: before), .leaveWaitlist)
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json(reg: "response_needed")), now: before), .respond)
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json(reg: "canceled")), now: before), .register)
    }

    func testCanceledOrStartedOffersNothing() throws {
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json(status: "canceled", reg: "in")), now: before), .none)
        XCTAssertEqual(JuniorClinicPlan.action(try clinic(json(reg: "in")), now: utc("2026-12-14T21:00:00Z")), .none)
    }

    func testChipIsTheClinicsCanceledElseALiveRegistration() throws {
        XCTAssertEqual(JuniorClinicPlan.chip(try clinic(json(status: "canceled", reg: "in"))), .canceled)
        XCTAssertEqual(JuniorClinicPlan.chip(try clinic(json(reg: "pool"))), .pool)
        XCTAssertNil(JuniorClinicPlan.chip(try clinic(json(reg: "canceled"))))
        XCTAssertNil(JuniorClinicPlan.chip(try clinic(json())))
    }

    /// The card redraws at the opening, the close and the start, and at
    /// nothing already past.
    func testTheCardRedrawsWhenWhatItOffersChanges() throws {
        let c = try clinic(json())
        let opens = utc("2026-12-10T13:00:00Z"), closes = utc("2026-12-14T18:00:00Z"), starts = utc("2026-12-14T21:00:00Z")
        XCTAssertEqual(JuniorClinicPlan.moments(c, after: utc("2026-12-09T00:00:00Z")), [opens, closes, starts])
        XCTAssertEqual(JuniorClinicPlan.moments(c, after: utc("2026-12-14T19:00:00Z")), [starts])
        XCTAssertEqual(JuniorClinicPlan.moments(try clinic(json(status: "canceled")), after: utc("2026-12-09T00:00:00Z")), [])
    }

    func testWordsInNewYorkTime() throws {
        let c = try clinic(json())
        XCTAssertEqual(JuniorClinicWords.dayLine(c), "Monday, December 14")
        XCTAssertEqual(JuniorClinicWords.timesLine(c), "4:00 PM – 5:30 PM")
        XCTAssertEqual(JuniorClinicWords.priceLine(c), "90 min, $25")
    }
}
