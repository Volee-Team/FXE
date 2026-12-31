//
//  AnswerDecoderTests.swift
//  FXETennisTests
//
//  The rule, written first: an answer that cannot be read fails exactly as it
//  did, and is reported once per build with the place where reading stopped. Nothing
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
    private let store = UserDefaults(suiteName: "AnswerDecoderTests")!
    private lazy var decoder = AnswerDecoder(store: store) { [told] in told.all.append($0) }

    override func setUp() { store.removePersistentDomain(forName: "AnswerDecoderTests") }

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

    func testTheNextLaunchDoesNotReportItAgain() {
        XCTAssertThrowsError(try read("[\(row("new"))]"))
        decoder = AnswerDecoder(store: store) { [told] in told.all.append($0) }
        XCTAssertThrowsError(try read("[\(row("new"))]"))
        XCTAssertEqual(told.all.count, 1)
    }

    func testAPhoneSendsAFewAndLeavesRoomForACrash() {
        enum Field: String, CodingKey, CaseIterable { case a, b, c, d, e, f, g, h, i, j, k, l }
        struct Wide: Decodable { init(from decoder: Decoder) throws {
            throw DecodingError.dataCorrupted(.init(codingPath: [Self.field], debugDescription: "")) }
            static var field = Field.a }
        XCTAssertGreaterThan(Field.allCases.count, AnswerDecoder.most)
        for field in Field.allCases { Wide.field = field; XCTAssertThrowsError(try decoder.decode(Wide.self, from: Data("{}".utf8))) }
        XCTAssertEqual(told.all.count, AnswerDecoder.most)
        XCTAssertLessThan(AnswerDecoder.most, PendingDiagnostics.maxKept / 2)
    }

    func testAKeyFromTheAnswerIsNeverInTheReport() {
        XCTAssertThrowsError(try decoder.decode([String: Row].self, from: Data(#"{"maria@example.com":{"id":1}}"#.utf8)))
        XCTAssertEqual(told.all, [.object(["reading": "Dictionary<String, Row>", "problem": "keyNotFound", "at": "{}.status"])])
    }

    /// Apple's key types differ by iOS version, so the rule is tried on shapes, not on names.
    func testOnlyANameWrittenInTheAppIsReported() {
        struct Text: CodingKey { var stringValue: String; var intValue: Int? { nil }
            init(stringValue: String) { self.stringValue = stringValue }; init?(intValue: Int) { nil } }
        enum Carried: CodingKey { case text(String)
            var stringValue: String { switch self { case let .text(text): text } }
            var intValue: Int? { nil }
            init?(stringValue: String) { self = .text(stringValue) }; init?(intValue: Int) { nil } }
        let keys: [CodingKey] = [Text(stringValue: "maria@example.com"), Carried.text("maria@example.com"), Row.CodingKeys.startsAt]
        let place = AnswerDecoder.place(Row.self, .dataCorrupted(.init(codingPath: keys, debugDescription: "maria@example.com")))
        XCTAssertEqual(place.objectValue?["at"], "{}.{}.starts_at")
    }

    func testItIsFiledWithTheCrashReports() async throws {
        let pending = PendingDiagnostics(directory: FileManager.default.temporaryDirectory.appendingPathComponent("Answers-\(UUID().uuidString)", isDirectory: true))
        defer { try? FileManager.default.removeItem(at: pending.directory) }
        await AnswerDecoder.file(.object(["at": "x"]), in: DiagnosticsOutbox(store: pending, isSignedIn: { false }, send: { _ in }))
        let row = try XCTUnwrap(pending.load().first)
        XCTAssertEqual(row.kind, .unreadable)
        XCTAssertEqual(row.payload, .object(["at": "x"]))
        XCTAssertNotNil(row.build)
    }

    func testARefusalThatIsNotTheDatabasesIsNotReported() {
        XCTAssertThrowsError(try decoder.decode(PostgrestError.self, from: Data("<html>".utf8)))
        XCTAssertEqual(told.all, [])
    }

    func testTheAppsClientUsesIt() {
        XCTAssertTrue(supabaseOptions.db.decoder is AnswerDecoder)
    }
}
