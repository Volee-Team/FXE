//
//  DiagnosticsReporterTests.swift
//  FXETennisTests
//
//  Crash and hang reports (DiagnosticsReporter.swift, decision 0035). The
//  rules, written before the tests: a row carries MetricKit's JSON as JSON
//  plus the four labels; a payload over the limit is replaced by a smaller
//  object that is still JSON and within the limit, keeps MetricKit's
//  metadata and says it was truncated; data that is not JSON makes no row;
//  waiting rows survive a round trip through the file, the newest 20 kept;
//  no answer keeps a row, a server refusal drops it (too_many_reports
//  silently), and a row queued during a send is not lost. A stack of any
//  depth is read, saved and read back on a small thread stack without
//  crashing, every frame kept until the size limit cuts it.
//

import XCTest
import Supabase
@testable import FXETennis

final class DiagnosticsReporterTests: XCTestCase {

    private var store: PendingDiagnostics!

    override func setUp() {
        store = PendingDiagnostics(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagnosticsTests-\(UUID().uuidString)", isDirectory: true))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: store.directory) }

    private func report(_ n: Int, kind: DiagnosticReport.Kind = .crash) -> DiagnosticReport {
        DiagnosticReport(kind: kind, appVersion: "0.1.0", build: "7", osVersion: "26.0",
                         device: "iPhone17,1", payload: .object(["n": .integer(n)]))
    }

    // MARK: - Row building

    func testRowCarriesTheJSONAndTheLabels() throws {
        let json = Data(#"{"diagnosticMetaData":{"appBuildVersion":"7"},"callStackTree":{"callStacks":[]}}"#.utf8)
        let row = try XCTUnwrap(DiagnosticReport.make(kind: .hang, json: json, appVersion: "0.1.0", build: "7",
                                                      osVersion: "26.0", device: "iPhone17,1"))
        XCTAssertEqual(row.kind, .hang)
        XCTAssertEqual(row.appVersion, "0.1.0")
        XCTAssertEqual(row.build, "7")
        XCTAssertEqual(row.osVersion, "26.0")
        XCTAssertEqual(row.device, "iPhone17,1")
        XCTAssertEqual(row.payload, .object([
            "diagnosticMetaData": .object(["appBuildVersion": .string("7")]),
            "callStackTree": .object(["callStacks": .array([])]),
        ]))
    }

    func testDataThatIsNotJSONMakesNoRow() {
        XCTAssertNil(DiagnosticReport.make(kind: .crash, json: Data("not json".utf8),
                                           appVersion: nil, build: nil, osVersion: nil, device: nil))
    }

    func testTheKindsAreExactlyTheServers() {
        // The server's check: crash, hang, cpu, disk, launch, unreadable.
        XCTAssertEqual(DiagnosticReport.Kind.allCases.map(\.rawValue), ["crash", "hang", "cpu", "disk", "launch", "unreadable"])
    }

    // MARK: - Size

    func testServerSizeCountsTheSpacesPostgresAdds() {
        // Compact {"a":1,"b":2} is 13 bytes; jsonb prints {"a": 1, "b": 2}, 16.
        XCTAssertEqual(DiagnosticReport.serverSize(of: .object(["a": .integer(1), "b": .integer(2)])), 16)
    }

    func testSmallPayloadIsUntouched() {
        let payload: AnyJSON = .object(["callStackTree": .string("short")])
        XCTAssertEqual(DiagnosticReport.fitted(payload, limit: 1000), payload)
    }

    func testOversizePayloadIsCutToValidJSONWithinTheLimitKeepingMetadata() throws {
        let metadata: AnyJSON = .object(["osVersion": .string("iPhone OS 26.0"), "appBuildVersion": .string("7")])
        let big: AnyJSON = .object([
            "diagnosticMetaData": metadata,
            "callStackTree": .string(String(repeating: "frame,", count: 20_000)),   // 120 KB
        ])
        let limit = DiagnosticReport.maxPayloadBytes
        XCTAssertGreaterThan(DiagnosticReport.serverSize(of: big), limit)

        let fitted = DiagnosticReport.fitted(big, limit: limit)
        XCTAssertLessThanOrEqual(DiagnosticReport.serverSize(of: fitted), limit)
        guard case let .object(object) = fitted else { return XCTFail("not an object: \(fitted)") }
        XCTAssertEqual(object["truncated"], .bool(true))
        XCTAssertEqual(object["original_bytes"], .integer(DiagnosticReport.serverSize(of: big)))
        XCTAssertEqual(object["diagnosticMetaData"], metadata)
        let head = try XCTUnwrap(object["head"]?.stringValue)
        XCTAssertFalse(head.isEmpty)
        // It round-trips as JSON, which a cut-off JSON string would not.
        let data = try JSONEncoder().encode(fitted)
        XCTAssertEqual(try JSONDecoder().decode(AnyJSON.self, from: data), fitted)
    }

    func testMakeAppliesTheLimit() throws {
        let json = Data(("{\"callStackTree\":\"" + String(repeating: "x", count: 100_000) + "\"}").utf8)
        let row = try XCTUnwrap(DiagnosticReport.make(kind: .cpu, json: json, appVersion: nil, build: nil,
                                                      osVersion: nil, device: nil))
        XCTAssertLessThanOrEqual(DiagnosticReport.serverSize(of: row.payload), DiagnosticReport.maxPayloadBytes)
        XCTAssertLessThan(DiagnosticReport.maxPayloadBytes, 65_536, "the phone must stop under the server's 64 KB")
    }

    // MARK: - Deep call stacks

    /// MetricKit's shape: each frame holds the next in `subFrames`.
    private func nestedStack(_ depth: Int, attributed: Bool = true) -> String {
        let frames = (0..<depth).map {
            #"{"binaryUUID":"70B89F27-1634-3580-A695-57CDB41D7743","offsetIntoBinaryTextSegment":\#($0),"sampleCount":1,"binaryName":"FXETennis","address":7170766264"#
        }
        return #"{"threadAttributed":\#(attributed),"callStackRootFrames":["#
            + frames.joined(separator: #","subFrames":["#) + "}" + String(repeating: "]}", count: depth - 1) + "]}"
    }

    private func nestedReport(_ stacks: String...) -> Data {
        Data(#"{"callStackTree":{"callStacks":[\#(stacks.joined(separator: ","))],"callStackPerThread":true},"diagnosticMetaData":{"signal":11}}"#.utf8)
    }

    /// Runs `work` with less stack than the queue MetricKit calls us on (544 KB).
    private func onASmallStack<T>(_ work: @escaping () -> T) -> T {
        let done = DispatchSemaphore(value: 0)
        var result: T?
        let thread = Thread { result = work(); done.signal() }
        thread.stackSize = 512 * 1024
        thread.start()
        done.wait()
        return result!
    }

    private func stacks(_ payload: AnyJSON) -> [[String: AnyJSON]] {
        payload.objectValue?["callStackTree"]?.objectValue?["callStacks"]?.arrayValue?.compactMap(\.objectValue) ?? []
    }

    func testAStackOfAnyDepthIsReadSavedAndReadBack() throws {
        let store = self.store!
        for depth in [150, 400, 600, 5000] {
            let json = nestedReport(nestedStack(depth))
            let (row, back) = onASmallStack { () -> (DiagnosticReport?, [DiagnosticReport]) in
                let row = DiagnosticReport.make(kind: .crash, json: json, appVersion: "1.1.1", build: "24",
                                                osVersion: "27.2.1", device: "iPhone17,1", limit: .max)
                store.save(row.map { [$0] } ?? [])
                return (row, store.load())
            }
            let payload = try XCTUnwrap(row, "\(depth) levels").payload
            XCTAssertEqual(back.map(\.payload), [payload], "\(depth) levels")
            XCTAssertEqual(payload.objectValue?["diagnosticMetaData"], .object(["signal": .integer(11)]))
            let frames = try XCTUnwrap(stacks(payload).first?["frames"]?.arrayValue)
            XCTAssertEqual(frames.count, depth)
            XCTAssertEqual(frames.last, .object([
                "binaryName": .string("FXETennis"), "binaryUUID": .string("70B89F27-1634-3580-A695-57CDB41D7743"),
                "offsetIntoBinaryTextSegment": .integer(depth - 1), "sampleCount": .integer(1), "depth": .integer(depth - 1),
            ]))
        }
    }

    func testADeepReportIsStillCutToTheLimitWithTheCrashedThreadFirst() throws {
        let json = nestedReport(nestedStack(300, attributed: false), nestedStack(600))
        let row = try XCTUnwrap(onASmallStack {
            DiagnosticReport.make(kind: .crash, json: json, appVersion: nil, build: nil, osVersion: nil, device: nil)
        })
        XCTAssertLessThanOrEqual(DiagnosticReport.serverSize(of: row.payload), DiagnosticReport.maxPayloadBytes)
        XCTAssertEqual(row.payload.objectValue?["truncated"], .bool(true))
        XCTAssertEqual(row.payload.objectValue?["diagnosticMetaData"], .object(["signal": .integer(11)]))

        let whole = try XCTUnwrap(DiagnosticReport.make(kind: .crash, json: json, appVersion: nil, build: nil,
                                                        osVersion: nil, device: nil, limit: .max))
        XCTAssertEqual(stacks(whole.payload).map { $0["threadAttributed"] }, [.bool(true), .bool(false)])
        XCTAssertEqual(stacks(whole.payload).first?["frames"]?.arrayValue?.count, 600)
    }

    /// Build 24 and earlier saved the nested shape; the next launch reads it.
    func testAnOldNestedFileDoesNotCrashTheLaunch() throws {
        let store = self.store!
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        let payload = String(decoding: nestedReport(nestedStack(400)), as: UTF8.self)
        let file = #"[{"id":"\#(UUID())","kind":"crash","build":"24","attempts":0,"payload":\#(payload)}]"#
        try Data(file.utf8).write(to: store.directory.appendingPathComponent("pending.json"))
        let rows = onASmallStack { store.load() }
        XCTAssertEqual(rows.first?.build, "24")
        XCTAssertEqual(rows.first.map { stacks($0.payload).first?["frames"]?.arrayValue?.count }, 400)
    }

    /// A hang's stacks branch: 0 calls 1 (which calls 2) and 3. Key order and
    /// spaces are as another encoder might write them.
    func testABranchingStackKeepsItsShapeInDepths() throws {
        let json = Data(#"""
        {"callStackTree": {"callStacks": [{"callStackRootFrames" : [
          {"subFrames": [{"subFrames": [{"offsetIntoBinaryTextSegment": 2}], "offsetIntoBinaryTextSegment": 1},
                         {"binaryName": "a \"b]} c", "offsetIntoBinaryTextSegment": 3, "subFrames": []}],
           "offsetIntoBinaryTextSegment": 0}]}]}}
        """#.utf8)
        let row = try XCTUnwrap(DiagnosticReport.make(kind: .hang, json: json, appVersion: nil, build: nil,
                                                      osVersion: nil, device: nil))
        let frames = try XCTUnwrap(stacks(row.payload).first?["frames"]?.arrayValue?.compactMap(\.objectValue))
        XCTAssertEqual(frames.map { $0["offsetIntoBinaryTextSegment"] }, [.integer(0), .integer(1), .integer(2), .integer(3)])
        XCTAssertEqual(frames.map { $0["depth"] }, [.integer(0), .integer(1), .integer(2), .integer(1)])
        XCTAssertEqual(frames.last?["binaryName"], .string("a \"b]} c"))
    }

    /// Some other deep shape loses that report, never the app.
    func testAnyOtherDeepNestingMakesNoRow() {
        let json = Data((String(repeating: "[", count: 300) + String(repeating: "]", count: 300)).utf8)
        XCTAssertNil(onASmallStack {
            DiagnosticReport.make(kind: .hang, json: json, appVersion: nil, build: nil, osVersion: nil, device: nil)
        })
    }

    // MARK: - The waiting file

    func testPendingFileRoundTrip() {
        XCTAssertEqual(store.load(), [])
        let rows = [report(1), report(2, kind: .launch)]
        store.append(rows)
        XCTAssertEqual(store.load(), rows)
        store.remove(rows[0].id)
        XCTAssertEqual(store.load(), [rows[1]])
        store.remove(rows[1].id)
        XCTAssertEqual(store.load(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("pending.json").path))
    }

    func testPendingFileKeepsTheNewestTwenty() {
        let rows = (1...25).map { report($0) }
        store.append(rows)
        XCTAssertEqual(store.load(), Array(rows.suffix(20)))
    }

    func testPendingDirectoryIsExcludedFromBackup() throws {
        store.append([report(1)])
        let values = try store.directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testAFileThatDoesNotDecodeIsEmpty() throws {
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: store.directory.appendingPathComponent("pending.json"))
        XCTAssertEqual(store.load(), [])
    }

    /// Too deep, or not a report at all: the ones around it still go out, and
    /// so do the ones before a file's broken end.
    func testOneUnreadableRowDoesNotLoseTheOthers() throws {
        let good = [report(1), report(2)]
        let texts = try good.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        let deep = #"{"payload":"# + String(repeating: "[", count: 40) + String(repeating: "]", count: 40) + "}"
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        for file in ["[\(texts[0]),\(deep),{\"a\":\"]}\"},\(texts[1])]", "[\(texts[0]),\(texts[1]),{\"id\":\"ab"] {
            try Data(file.utf8).write(to: store.directory.appendingPathComponent("pending.json"))
            XCTAssertEqual(store.load(), good)
        }
    }

    func testRepeatedUnreadableFailuresDropTheRow() {
        let row = report(1)
        store.append([row])
        for _ in 1..<DiagnosticReport.maxAttempts { store.recordAttempt(row.id) }
        XCTAssertEqual(store.load().first?.attempts, DiagnosticReport.maxAttempts - 1)
        store.recordAttempt(row.id)
        XCTAssertEqual(store.load(), [])
    }

    // MARK: - What a send's failure means

    func testOutcomes() {
        XCTAssertEqual(DiagnosticSendOutcome.after(URLError(.notConnectedToInternet)), .keep)
        XCTAssertEqual(DiagnosticSendOutcome.after(URLError(.timedOut)), .keep)
        XCTAssertEqual(DiagnosticSendOutcome.after(PostgrestError(code: "P0001", message: "too_many_reports")), .drop)
        XCTAssertEqual(DiagnosticSendOutcome.after(PostgrestError(code: "22023", message: "payload_too_large")), .drop)
        XCTAssertEqual(DiagnosticSendOutcome.after(PostgrestError(code: "22023", message: "invalid_kind")), .drop)
        XCTAssertEqual(DiagnosticSendOutcome.after(PostgrestError(code: "42501", message: "not_authenticated")), .keep)
        XCTAssertEqual(DiagnosticSendOutcome.after(PostgrestError(code: "P0002", message: "account_not_found")), .keep)
        // An expired login is "not signed in yet", not a refusal of the report.
        XCTAssertEqual(DiagnosticSendOutcome.after(PostgrestError(code: "PGRST303", message: "JWT expired")), .keep)
        // A gateway body with no code never reached the database.
        XCTAssertEqual(DiagnosticSendOutcome.after(PostgrestError(message: "upstream timeout")), .keep)
    }

    // MARK: - The outbox

    func testSignedOutSendsNothingAndKeepsEverything() async {
        let sent = Sent()
        let outbox = DiagnosticsOutbox(store: store, isSignedIn: { false }, send: { await sent.add($0) })
        await outbox.enqueue([report(1)])
        let count = await sent.rows.count
        XCTAssertEqual(count, 0)
        XCTAssertEqual(store.load().count, 1)
    }

    func testSignedInSendsAndEmptiesTheFile() async {
        let sent = Sent()
        let outbox = DiagnosticsOutbox(store: store, isSignedIn: { true }, send: { await sent.add($0) })
        let rows = [report(1), report(2)]
        await outbox.enqueue(rows)
        let got = await sent.rows
        XCTAssertEqual(got, rows)
        XCTAssertEqual(store.load(), [])
    }

    func testOfflineKeepsTheRowsForNextTime() async {
        let outbox = DiagnosticsOutbox(store: store, isSignedIn: { true }, send: { _ in throw URLError(.notConnectedToInternet) })
        let rows = [report(1), report(2)]
        await outbox.enqueue(rows)
        XCTAssertEqual(store.load(), rows)   // attempts not counted for no answer
    }

    func testTooManyReportsIsDroppedSilently() async {
        let outbox = DiagnosticsOutbox(store: store, isSignedIn: { true },
                                       send: { _ in throw PostgrestError(code: "P0001", message: "too_many_reports") })
        await outbox.enqueue([report(1), report(2)])
        XCTAssertEqual(store.load(), [])
    }

    func testARowQueuedDuringASendIsKept() async {
        let late = report(99)
        let store = self.store!
        let outbox = DiagnosticsOutbox(store: store, isSignedIn: { true }, send: { row in
            // MetricKit delivering more while the first send is on the wire.
            if row.payload == .object(["n": .integer(1)]) { store.append([late]) }
            throw URLError(.timedOut)
        })
        await outbox.enqueue([report(1)])
        XCTAssertEqual(store.load().map(\.id).last, late.id)
        XCTAssertEqual(store.load().count, 2)
    }
}

private actor Sent {
    var rows: [DiagnosticReport] = []
    func add(_ row: DiagnosticReport) { rows.append(row) }
}
