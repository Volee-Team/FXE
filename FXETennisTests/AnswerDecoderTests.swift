//
//  AnswerDecoderTests.swift
//  FXETennisTests
//
//  The rule, written first: an answer that cannot be read fails exactly as it
//  did, and is reported once with the place where reading stopped. Nothing
//  from the answer itself is in the report. An answer that reads, and a refusal
//  the library could not read, report nothing.
//

import XCTest
import Supabase
@testable import FXETennis

final class AnswerDecoderTests: XCTestCase {
    private struct Row: Decodable { let id: Int; let startsAt: Date; let status: Status
        enum CodingKeys: String, CodingKey { case id, status; case startsAt = "starts_at" } }
    private enum Status: String, Decodable { case `in`, pool }
    private final class Told: @unchecked Sendable { var all: [AnyJSON] = [] }

    private let told = Told()
    private lazy var decoder = AnswerDecoder { [told] in told.all.append($0) }

    private func read(_ json: String) throws -> [Row] { try decoder.decode([Row].self, from: Data(json.utf8)) }
    private func row(_ status: String = "in", at: String = "starts_at") -> String {
        #"{"id":1,"\#(at)":"2026-12-28T16:00:00.123456+00:00","status":"\#(status)"}"#
    }

    func testAnAnswerThatReadsReportsNothing() throws {
        XCTAssertEqual(try read("[\(row())]").count, 1)
        XCTAssertEqual(told.all, [])
    }

    func testARenamedFieldIsReportedWithItsPlace() {
        XCTAssertThrowsError(try read("[\(row(at: "began_at"))]")) { XCTAssertTrue($0 is DecodingError) }
        XCTAssertEqual(told.all, [.object(["reading": "Array<Row>", "problem": "keyNotFound", "at": "[].starts_at"])])
    }

    func testAValueFromTheAnswerIsNeverInTheReport() throws {
        XCTAssertThrowsError(try read("[\(row("Maria Secret"))]"))
        XCTAssertEqual(told.all, [.object(["reading": "Array<Row>", "problem": "dataCorrupted", "at": "[].status"])])
    }

    func testTheSameFaultInAnyRowIsOneReport() {
        for json in ["[\(row("new"))]", "[\(row()),\(row("newer"))]", "[\(row("new"))]"] { XCTAssertThrowsError(try read(json)) }
        XCTAssertEqual(told.all.count, 1)
    }

    func testARefusalThatIsNotTheDatabasesIsNotReported() {
        XCTAssertThrowsError(try decoder.decode(PostgrestError.self, from: Data("<html>".utf8)))
        XCTAssertEqual(told.all, [])
    }

    func testTheAppsClientUsesIt() {
        XCTAssertTrue(supabaseOptions.db.decoder is AnswerDecoder)
    }
}
