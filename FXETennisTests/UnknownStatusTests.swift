import XCTest
@testable import FXETennis

/// A status the server adds later must cost an installed phone one word on one
/// card, never the whole list (backlog, 2026-12-27). People keep a release for
/// months, and an array with one row it cannot decode decodes to nothing.
final class UnknownStatusTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode(type, from: Data(json.utf8))
    }

    private func row(_ status: String) -> String {
        """
        {"id":"\(UUID())","clinic_id":"\(UUID())","player_id":"\(UUID())","status":"\(status)","paid":false}
        """
    }

    func testOneNewStatusDoesNotEmptyMyClinics() throws {
        let mine = try decode([MyRegistration].self, "[\(row("in")),\(row("on_hold")),\(row("pool"))]")
        XCTAssertEqual(mine.map(\.status), [.in_, .unknown, .pool])
    }

    func testEveryStatusTheDatabaseHasTodayIsStillRead() throws {
        let mine = try decode([MyRegistration].self,
                              "[\(["in", "pool", "response_needed", "canceled"].map(row).joined(separator: ","))]")
        XCTAssertEqual(mine.map(\.status), [.in_, .pool, .responseNeeded, .canceled])
    }

    /// No chip and no words: this version has none for it.
    func testAnUnknownStatusShowsNothing() {
        XCTAssertNil(RegistrationStatus.unknown.display)
        for known in [RegistrationStatus.in_, .pool, .responseNeeded, .canceled] { XCTAssertNotNil(known.display) }
    }

    /// It counts as held, so the page never offers Register on top of it.
    func testAClinicHeldWithAnUnknownStatusIsStillHers() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clinic = ClinicPublic(id: UUID(), name: "Evening Coed", audience: "coed", category: nil, description: nil,
                                  startsAt: start, endsAt: start.addingTimeInterval(3600), memberOpensAt: nil,
                                  publicOpensAt: nil, closesAt: nil, status: "published", canceledAt: nil,
                                  memberPriceCents: 1800, nonmemberPriceCents: 2300, durationMinutes: 60)
        let reg = MyRegistration(id: UUID(), clinicId: clinic.id, playerId: UUID(), status: .unknown, paid: false,
                                 canceledAt: nil, lateCancel: nil, courtesyUsed: nil)
        let next = NextClinic.pick(clinics: [clinic], registrations: [reg], now: start.addingTimeInterval(-7200))
        XCTAssertEqual(next?.clinic.id, clinic.id)
        XCTAssertTrue(NextClinic.line(for: clinic, status: .unknown).hasSuffix("."), "no word after the time")
        XCTAssertFalse(NextClinic.line(for: clinic, status: .unknown).contains("You're In!"))
    }

    func testPastDoesNotCallItPlayed() {
        let past = PastClinic(registrationId: UUID(), clinicId: UUID(), name: "Evening Coed", startsAt: .now, endsAt: .now,
                              durationMinutes: 60, category: nil, status: .unknown, noShow: false, lateCancel: false,
                              priceCentsCharged: 1800, paid: false)
        XCTAssertFalse(past.outcomeIsPlayed)
    }
}
