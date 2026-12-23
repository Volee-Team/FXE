//
//  OverlappingLoadsTests.swift
//  FXETennisTests
//
//  Coming back to the app, a push and the reload after Register can overlap.
//  The rule: the load that started last is what stays on screen, whichever
//  answers last; and a failure never replaces a newer answer.
//

import XCTest
@testable import FXETennis

@MainActor
final class OverlappingLoadsTests: XCTestCase {
    /// Answers the first caller only once `release` is called; later callers at once.
    private final class FirstWaits {
        private var calls = 0
        private let (gate, open) = AsyncStream<Void>.makeStream()
        var started: Bool { calls > 0 }
        /// 1 for the first call, 2 for the second, ...
        func turn() async -> Int {
            calls += 1
            let mine = calls
            if mine == 1 { for await _ in gate { break } }
            return mine
        }
        func release() { open.yield(); open.finish() }
    }

    /// Runs `load` twice, the first answering after the second.
    private func overlap(_ waits: FirstWaits, _ load: @escaping @MainActor () async -> Void) async {
        let first = Task { await load() }
        while !waits.started { await Task.yield() }
        await load()
        waits.release()
        await first.value
    }

    private func clinic(_ name: String) -> ClinicPublic {
        let starts = Date().addingTimeInterval(86_400)
        return ClinicPublic(id: UUID(), name: name, audience: "coed", category: nil, description: nil,
                            startsAt: starts, endsAt: starts.addingTimeInterval(3600),
                            memberOpensAt: nil, publicOpensAt: nil, closesAt: nil, status: "published",
                            canceledAt: nil, memberPriceCents: 1800, nonmemberPriceCents: 2300, durationMinutes: 60)
    }

    private func child(_ name: String) -> Child {
        Child(id: UUID(), firstName: name, lastName: "Lopez", dateOfBirth: "2016-05-01", age: 10, waiverStatus: .signed)
    }

    private func program(_ name: String) -> JuniorProgram {
        JuniorProgram(id: UUID(), name: name, description: "", ageGuidance: "", needsApproval: false, sortOrder: 1)
    }

    func testTheClinicsList() async {
        let waits = FirstWaits()
        let old = clinic("old"), new = clinic("new")
        let model = ClinicsViewModel(reads: .init(clinics: { await waits.turn() == 1 ? [old] : [new] },
                                                  registrations: { [] }, beyond: { [] }))
        await overlap(waits) { await model.load() }
        XCTAssertEqual(model.clinics.map(\.name), ["new"])
        XCTAssertFalse(model.loading)
    }

    func testAnOlderFailureSaysNothingOverANewerList() async {
        let waits = FirstWaits()
        let new = clinic("new")
        let model = ClinicsViewModel(reads: .init(clinics: {
            if await waits.turn() == 1 { throw URLError(.timedOut) }
            return [new]
        }, registrations: { [] }, beyond: { [] }))
        await overlap(waits) { await model.load() }
        XCTAssertNil(model.loadError)
        XCTAssertEqual(model.clinics.map(\.name), ["new"])
    }

    /// The other way round: the newer load failed, the older one did not. Its
    /// list is better than none, but it may be from before a sign-up, so the
    /// line stays until a load that started later answers.
    func testAnOlderAnswerStillCountsWhenTheNewerLoadFailed() async {
        let waits = FirstWaits()
        let old = clinic("old")
        let model = ClinicsViewModel(reads: .init(clinics: {
            if await waits.turn() == 2 { throw URLError(.timedOut) }
            return [old]
        }, registrations: { [] }, beyond: { [] }))
        await overlap(waits) { await model.load() }
        XCTAssertNotNil(model.loadError)
        XCTAssertEqual(model.clinics.map(\.name), ["old"])
        await model.load()
        XCTAssertNil(model.loadError)
    }

    func testAChildsPageKeepsTheLineWhenAnOlderAnswerLands() async {
        let family = FirstWaits(), page = FirstWaits(), sam = UUID()
        var reads = juniors()
        reads.children = { if await family.turn() == 2 { throw URLError(.timedOut) } else { return [] } }
        reads.sessions = { _ in if await page.turn() == 2 { throw URLError(.timedOut) } else { return [] } }
        let model = JuniorsModel(reads: reads)
        await overlap(family) { await model.load() }
        await overlap(page) { await model.loadSessions(for: sam) }
        XCTAssertNotNil(model.loadError)
        XCTAssertNotNil(model.sessionsError[sam])
        XCTAssertNotNil(model.sessions[sam])
        await model.load()
        await model.loadSessions(for: sam)
        XCTAssertNil(model.loadError)
        XCTAssertNil(model.sessionsError[sam])
    }

    /// Ann's answer lands after she signed out and Ben signed in: it is not
    /// kept for him, nor for her.
    func testAListAskedForByOnePersonIsNotKeptForAnother() async {
        let waits = FirstWaits()
        let ann = UUID(), ben = UUID()
        let hers = clinic("hers")
        var signedIn = ann
        let store = SnapshotStore(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("overlap-\(UUID().uuidString)"))
        defer { store.removeAll() }
        let model = ClinicsViewModel(reads: .init(clinics: { _ = await waits.turn(); return [hers] },
                                                  registrations: { [] }, beyond: { [] },
                                                  user: { signedIn }, store: store))
        let load = Task { await model.load() }
        while !waits.started { await Task.yield() }
        signedIn = ben
        waits.release()
        await load.value
        XCTAssertNil(store.load(for: ben))
        XCTAssertNil(store.load(for: ann))
        await model.load()
        XCTAssertEqual(store.load(for: ben)?.clinics.map(\.name), ["hers"])
    }

    private func juniors() -> JuniorsModel.Reads {
        .init(children: { [] }, programs: { [] }, approvals: { [] }, bookings: { [] }, phone: { nil },
              sessions: { _ in [] }, clinics: { _ in [] }, childPrograms: { _ in [] })
    }

    func testMyChildren() async {
        let waits = FirstWaits()
        let old = child("Old"), new = child("New")
        var reads = juniors()
        reads.children = { await waits.turn() == 1 ? [old] : [new] }
        let model = JuniorsModel(reads: reads)
        await overlap(waits) { await model.load() }
        XCTAssertEqual(model.children.map(\.firstName), ["New"])
    }

    /// Register, then the reload that began before it lands last. Each child
    /// has their own count: a sibling's load does not drop this one.
    func testAChildsSessions() async {
        let waits = FirstWaits()
        let sam = UUID(), ann = UUID()
        let before = program("before"), after = program("after")
        var reads = juniors()
        reads.childPrograms = { $0 == ann ? [] : await waits.turn() == 1 ? [before] : [after] }
        let model = JuniorsModel(reads: reads)
        await overlap(waits) { await model.loadSessions(for: sam) }
        XCTAssertEqual(model.childPrograms[sam]?.map(\.name), ["after"])

        let slow = FirstWaits()
        reads.childPrograms = { $0 == ann ? [] : await slow.turn() == 1 ? [before] : [after] }
        let both = JuniorsModel(reads: reads)
        let first = Task { await both.loadSessions(for: sam) }
        while !slow.started { await Task.yield() }
        await both.loadSessions(for: ann)
        slow.release()
        await first.value
        XCTAssertEqual(both.childPrograms[sam]?.map(\.name), ["before"])
    }

    func testAnOlderFailureOnTheChildrensPages() async {
        let sam = UUID()
        let list = FirstWaits(), page = FirstWaits()
        var reads = juniors()
        reads.children = { if await list.turn() == 1 { throw URLError(.timedOut) } else { return [] } }
        reads.sessions = { _ in if await page.turn() == 1 { throw URLError(.timedOut) } else { return [] } }
        let model = JuniorsModel(reads: reads)
        await overlap(list) { await model.load() }
        await overlap(page) { await model.loadSessions(for: sam) }
        XCTAssertNil(model.loadError)
        XCTAssertNil(model.sessionsError[sam])
    }

    /// Both kinds of load bring the family's bookings.
    func testBookingsFromAnOlderLoadOfTheOtherKind() async throws {
        let waits = FirstWaits()
        let booked = try JSONDecoder().decode(JuniorBooking.self, from: Data(Self.booking.utf8))
        var reads = juniors()
        reads.bookings = { await waits.turn() == 1 ? [] : [booked] }
        let model = JuniorsModel(reads: reads)
        let first = Task { await model.load() }
        while !waits.started { await Task.yield() }
        await model.loadSessions(for: UUID())
        waits.release()
        await first.value
        XCTAssertEqual(model.bookings.count, 1)
    }

    private static let booking = """
    {"kind":"session","id":"33333333-3333-4333-8333-333333333333","child_id":"0b5a1f1e-1111-4222-8333-444455556666",
     "child_first_name":"Sam","session_id":"11111111-1111-4111-8111-111111111111","program_name":"Red Dot","title":"",
     "weekday":1,"class_date":null,"start_time":"16:00:00","end_time":"17:00:00","status":"in","price_cents":2500,
     "paid":false,"cant_attend":null}
    """
}
