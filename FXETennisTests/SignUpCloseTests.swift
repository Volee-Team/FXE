//
//  SignUpCloseTests.swift
//  FXETennisTests
//
//  When sign-up closes, changed from Tara's phone. Moments written in UTC,
//  worked by hand from New York's clock.
//

import Supabase
import XCTest
@testable import FXETennis

final class SignUpCloseTests: XCTestCase {
    private func at(_ utc: String) -> Date { ISO8601DateFormatter().date(from: utc)! }

    private let late = "Sign-up can't close after the clinic starts."
    private let early = "Sign-up can't close before it opens."

    func testItClosesAfterItOpensAndNotAfterTheStart() {
        let opens = at("2027-01-07T13:00:00Z"), starts = at("2027-01-12T14:00:00Z")
        XCTAssertNil(SignUpClose.refusal(at("2027-01-12T11:00:00Z"), was: nil, starts: starts, opens: opens))
        XCTAssertNil(SignUpClose.refusal(starts, was: nil, starts: starts, opens: opens), "up to the start itself")
        XCTAssertEqual(SignUpClose.refusal(starts.addingTimeInterval(60), was: nil, starts: starts, opens: opens), late)
        XCTAssertEqual(SignUpClose.refusal(opens.addingTimeInterval(-60), was: nil, starts: starts, opens: opens), early)
        XCTAssertEqual(SignUpClose.refusal(opens, was: nil, starts: starts, opens: opens), early, "it would never be open")
        XCTAssertNil(SignUpClose.refusal(opens.addingTimeInterval(-60), was: nil, starts: starts, opens: nil), "no opening known")
        // Hers to fix only when she picked it: a close already before the
        // opening, and left alone, stops nothing.
        let old = opens.addingTimeInterval(-60)
        XCTAssertNil(SignUpClose.refusal(old, was: old, starts: starts, opens: opens))
        XCTAssertEqual(SignUpClose.refusal(old.addingTimeInterval(-60), was: old, starts: starts, opens: opens), early)
    }

    /// 2026-11-01, 2:00 AM goes back to 1:00. 1:45 before the change (05:45Z)
    /// is earlier than 1:15 after it (06:15Z), though the clock reads later.
    func testTheNightTheClocksGoBack() {
        let before = at("2026-11-01T05:45:00Z"), after = at("2026-11-01T06:15:00Z")
        XCTAssertNil(SignUpClose.refusal(before, was: nil, starts: after, opens: nil))
        XCTAssertEqual(SignUpClose.refusal(after, was: nil, starts: before, opens: nil), late)
        XCTAssertNil(SignUpClose.refusal(after, was: nil, starts: at("2026-11-01T14:00:00Z"), opens: before))
        XCTAssertEqual(SignUpClose.refusal(before, was: nil, starts: at("2026-11-01T14:00:00Z"), opens: after), early)
    }

    /// 2027-03-14, 2:00 AM becomes 3:00: 11:00Z is 7 AM that day, 6 AM the day before.
    func testTheLineIsNewYorksClock() {
        func words(_ utc: String) -> String { SignUpClose.line(at(utc)).replacingOccurrences(of: "\u{202F}", with: " ") }
        XCTAssertEqual(words("2027-03-13T11:00:00Z"), "Sat, Mar 13 at 6:00 AM")
        XCTAssertEqual(words("2027-03-14T11:00:00Z"), "Sun, Mar 14 at 7:00 AM")
    }

    func testOnlyBeforeTheStartAndNotOnceCanceled() {
        let now = at("2027-01-12T14:00:00Z")
        func clinic(_ status: String, startsIn seconds: Double) -> ClinicAdmin {
            ClinicAdmin(id: UUID(), name: "Evening Coed", audience: "coed", category: nil, startsAt: now.addingTimeInterval(seconds),
                        endsAt: now.addingTimeInterval(seconds + 3600), status: status, internalCapacity: 8)
        }
        XCTAssertTrue(SignUpClose.canChange(clinic("published", startsIn: 60), now: now))
        XCTAssertTrue(SignUpClose.canChange(clinic("draft", startsIn: 60), now: now))
        XCTAssertFalse(SignUpClose.canChange(clinic("published", startsIn: 0), now: now))
        XCTAssertFalse(SignUpClose.canChange(clinic("canceled", startsIn: 60), now: now))
    }

    /// A start time sent along would move the clinic's end and its opening.
    func testSavingSendsTheClinicAndTheCloseAndNothingElse() async throws {
        let server = PhotoStub.server(), id = UUID()
        PhotoStub.answer = { _ in (200, Data("{}".utf8)) }
        try await AdminRepository.setCloses(clinic: id, at: at("2027-01-12T11:00:00Z"), to: server)
        let sent = PhotoStub.asked[0]
        XCTAssertEqual(sent.request.url?.path, "/rest/v1/rpc/admin_upsert_clinic")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: sent.body) as? [String: String])
        XCTAssertEqual(body.keys.sorted(), ["p_closes_at", "p_id"])
        XCTAssertEqual(body["p_id"].flatMap(UUID.init(uuidString:)), id)
        XCTAssertEqual(body["p_closes_at"]?.hasPrefix("2027-01-12T11:00:00"), true, body["p_closes_at"] ?? "")
    }

    /// clinics_admin sends all three; a server that does not still decodes.
    func testThePhoneReadsTheTimesAndDoesWithoutThem() throws {
        func row(_ more: String) throws -> ClinicAdmin {
            let d = JSONDecoder()
            d.dateDecodingStrategy = .iso8601
            return try d.decode(ClinicAdmin.self, from: Data("""
            {"id":"\(UUID())","name":"x","audience":"coed","category":null,"starts_at":"2027-01-12T14:00:00Z",
             "ends_at":"2027-01-12T15:00:00Z","status":"published","internal_capacity":8\(more)}
            """.utf8))
        }
        let full = try row(#","member_opens_at":"2027-01-07T13:00:00Z","public_opens_at":"2027-01-08T17:00:00Z","closes_at":"2027-01-12T11:00:00Z""#)
        XCTAssertEqual(full.memberOpensAt, at("2027-01-07T13:00:00Z"))
        XCTAssertEqual(full.publicOpensAt, at("2027-01-08T17:00:00Z"))
        XCTAssertEqual(full.closesAt, at("2027-01-12T11:00:00Z"))
        XCTAssertNil(try row("").closesAt)
    }
}
