//
//  ClinicBoardTests.swift
//  FXETennisTests
//
//  Who sees which messages, with which photos. One message this version
//  cannot fully read never costs anyone the rest of the board.
//

import XCTest
@testable import FXETennis

@MainActor
final class ClinicBoardTests: XCTestCase {
    private func decode(_ json: String) throws -> [ClinicMessage] {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try d.decode([ClinicMessage].self, from: Data(json.utf8))
    }

    private func row(_ body: String, _ extra: String) -> String {
        #"{"id":"\#(UUID())","body":"\#(body)","sent_at":"2026-12-31T15:00:00Z"\#(extra)}"#
    }

    func testPhotosAreReadAndNoneIsNone() throws {
        let board = try decode("[" + [
            row("two", #","photo_paths":["c/1.jpg","c/2.jpg"]"#),
            row("none", #","photo_paths":[]"#),
            row("null", #","photo_paths":null"#),
            row("older server", ""),
            row("newer server", #","photo_paths":[{"path":"c/1.jpg"}]"#),
            row("a player's row", #","clinic_id":"\#(UUID())","audience":"everyone","photo_paths":["c/3.jpg"]"#),
        ].joined(separator: ",") + "]")
        XCTAssertEqual(board.map(\.body), ["two", "none", "null", "older server", "newer server", "a player's row"])
        XCTAssertEqual(board.map(\.photoPaths), [["c/1.jpg", "c/2.jpg"], [], [], [], [], ["c/3.jpg"]])
    }

    private func message(_ body: String, _ id: UUID = UUID(), at seconds: Double) -> ClinicMessage {
        ClinicMessage(id: id, body: body, sentAt: Date(timeIntervalSince1970: seconds))
    }

    private func board(isPro: Bool, mine: [ClinicMessage], pros: [ClinicMessage]?) async -> [String] {
        var reads = ClinicDetailModel.Reads()
        reads.registrations = { [] }
        reads.clinic = { _ in nil }
        reads.approvals = { _ in [] }
        reads.messages = { _ in mine }
        reads.proMessages = { _ in
            guard let pros else { throw URLError(.timedOut) }
            return pros
        }
        let model = ClinicDetailModel(reads: reads)
        model.isPro = isPro
        await model.load(clinicId: UUID())
        return model.messages.map(\.body)
    }

    /// One of her pros, 2026-12-28: "I miss like half the message".
    func testAProReadsTheClinicsMessages() async {
        let all = [message("second", at: 20), message("first", at: 10)]
        let seen = await board(isPro: true, mine: [], pros: all)
        XCTAssertEqual(seen, ["first", "second"], "oldest first, as a player's")
    }

    /// A pro who plays keeps the one sent to them alone, and sees none twice.
    func testAProWhoPlaysHasBothOnce() async {
        let shared = UUID()
        let seen = await board(isPro: true, mine: [message("everyone", shared, at: 10), message("just you", at: 15)],
                               pros: [message("waitlist", at: 20), message("everyone", shared, at: 10)])
        XCTAssertEqual(seen, ["everyone", "just you", "waitlist"])
    }

    /// A pro who plays is a player first: the clinic's board not loading takes
    /// nothing from their own.
    func testAProKeepsTheirOwnWhenTheClinicsBoardFails() async {
        let seen = await board(isPro: true, mine: [message("just you", at: 15)], pros: nil)
        XCTAssertEqual(seen, ["just you"])
    }

    func testAPlayerNeverAsksForThePros() async {
        let seen = await board(isPro: false, mine: [message("mine", at: 10)], pros: [message("waitlist", at: 20)])
        XCTAssertEqual(seen, ["mine"])
    }
}
