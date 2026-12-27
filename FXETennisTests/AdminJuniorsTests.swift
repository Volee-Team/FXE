import Supabase
import XCTest
@testable import FXETennis

/// Tara's juniors on her phone: which sessions are listed and in what order,
/// the counts, and the page when a read or a tap goes wrong. A number that did
/// not come is said to be missing, never drawn as zero.
@MainActor
final class AdminJuniorsTests: XCTestCase {
    private struct Down: Error {}
    /// Friday 2027-01-15, 3:00 AM in New York.
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let red = UUID(), orange = UUID()

    private final class Switch: @unchecked Sendable { var down = false }

    /// Holds a read back until opened.
    private actor Gate {
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []
        func pass() async {
            if isOpen { return }
            await withCheckedContinuation { waiting.append($0) }
        }
        func open() { isOpen = true; waiting.forEach { $0.resume() }; waiting = [] }
    }

    private actor Calls {
        private(set) var n = 0
        func next() -> Int { n += 1; return n }
        func first() async { while n == 0 { try? await Task.sleep(for: .milliseconds(5)) } }
    }

    private func session(_ title: String, program: UUID? = nil, status: String = "published",
                         dates: [String] = ["2027-01-11", "2027-01-18"], signedUp: Int? = 6) -> AdminJuniorSession {
        let program = program ?? red
        return AdminJuniorSession(id: UUID(), programId: program, programName: program == red ? "Red Dot" : "Orange Dot",
                                  title: title, weekday: 1, firstDate: dates[0], lastDate: dates.last!,
                                  startTime: "16:00:00", endTime: "17:00:00", status: status, classDates: dates,
                                  capacity: 8, signedUp: signedUp, dropinsRequested: 2)
    }

    private func dropin(_ name: String, on date: String = "2027-01-18", status: String = "requested") -> AdminDropinRequest {
        AdminDropinRequest(dropinId: UUID(), programName: "Red Dot", classDate: date, startsAt: "\(date)T21:00:00+00:00",
                           childFirstName: name, childLastName: "Lee", age: 5, parentFirstName: "Sarah",
                           parentLastName: "Lee", status: status)
    }

    private func signup(_ name: String) -> AdminJuniorSignup {
        AdminJuniorSignup(id: UUID(), childFirstName: name, childLastName: "Lee", status: "in")
    }

    private func reads(_ s: AdminJuniorSession, roster: [AdminJuniorSignup] = [], dropins: [AdminDropinRequest] = []) -> AdminJuniorSessionReads {
        AdminJuniorSessionReads(session: { _ in s }, days: { _ in [AdminJuniorDay(classDate: "2027-01-18")] },
                                roster: { _ in roster }, dropins: { _ in dropins }, decide: { _, _ in })
    }

    // MARK: - the list

    func testProgramsAndSessionsKeepTheServersOrder() {
        let rows = [session("b", program: orange), session("c"), session("a", program: orange)]
        let out = AdminJuniors.programs(rows, now: now)
        XCTAssertEqual(out.map(\.name), ["Orange Dot", "Red Dot"])
        XCTAssertEqual(out.map { $0.sessions.map(\.name) }, [["b", "a"], ["c"]])
    }

    func testCanceledIsHiddenAndADraftIsNot() {
        let rows = [session("canceled", status: "canceled"), session("draft", status: "draft")]
        XCTAssertEqual(AdminJuniors.programs(rows, now: now).flatMap { $0.sessions.map(\.name) }, ["draft"])
        XCTAssertTrue(rows[1].isDraft)
    }

    /// Finished means its last class has ended: 5:00 PM in New York on
    /// January 11 is 22:00 UTC. Its last date being a day off, the class
    /// before it was the last.
    func testAFinishedSessionLeavesTheList() {
        let s = session("s", dates: ["2027-01-04", "2027-01-11"])
        let end = Date(timeIntervalSince1970: 1_799_704_800)
        XCTAssertFalse(s.isOver(now: end.addingTimeInterval(-1)))
        XCTAssertTrue(s.isOver(now: end))
        var dayOff = session("s", dates: ["2027-01-04", "2027-01-11", "2027-01-18"])
        dayOff.classDates = ["2027-01-04", "2027-01-11"]
        XCTAssertTrue(dayOff.isOver(now: end))
        XCTAssertTrue(AdminJuniors.programs([s], now: now).isEmpty)
    }

    func testAFailedReadIsNotAnEmptyList() async {
        let net = Switch(), s = session("s")
        let model = AdminJuniorsModel(reads: .init(sessions: { if net.down { throw Down() }; return [s] }))
        net.down = true
        await model.load()
        XCTAssertFalse(model.loaded)
        XCTAssertEqual(model.loadLine, "Couldn't load juniors.")
        net.down = false
        await model.load()
        XCTAssertNil(model.loadLine)
        net.down = true
        await model.load()
        XCTAssertEqual(model.sessions, [s])
        XCTAssertEqual(model.loadLine, "Couldn't load juniors.")
    }

    /// Opening a session stops the list's load: Back must not say it failed.
    func testALoadStoppedByLeavingIsNotAFailure() async {
        let gate = Gate(), calls = Calls(), s = session("s")
        let list = AdminJuniorsModel(reads: .init(sessions: { _ = await calls.next(); await gate.pass(); throw CancellationError() }))
        let pageCalls = Calls()
        var r = reads(s)
        r.dropins = { _ in _ = await pageCalls.next(); await gate.pass(); throw CancellationError() }
        let page = AdminJuniorSessionModel(session: s, reads: r)
        let loads = [Task { await list.load() }, Task { await page.load() }]
        await calls.first()
        await pageCalls.first()
        loads.forEach { $0.cancel() }
        await gate.open()
        for load in loads { await load.value }
        XCTAssertNil(list.loadLine)
        XCTAssertNil(page.loadLine(.dropins))
    }

    func testTheListKeepsTheNewerOfTwoLoads() async {
        let gate = Gate(), calls = Calls(), old = session("old"), new = session("new")
        let model = AdminJuniorsModel(reads: .init(sessions: {
            if await calls.next() == 1 { await gate.pass(); return [old] }
            return [new]
        }))
        let first = Task { await model.load() }
        await calls.first()
        await model.load()
        await gate.open()
        await first.value
        XCTAssertEqual(model.sessions.map(\.name), ["new"])
    }

    // MARK: - the counts

    func testTheCountsReadAsOnTheLaptop() {
        XCTAssertEqual(AdminJuniors.counts(session("s")), .init(line: "6 signed up, 2 drop-ins waiting. Max 8.", missing: false))
        let day = AdminJuniorDay(classDate: "2027-01-18", capacity: 8, signedUp: 6, cantAttend: 1, dropinsApproved: 1, dropinsRequested: 0)
        XCTAssertEqual(AdminJuniors.counts(day), .init(line: "6 signed up, 1 can't attend, 1 drop-in, 0 asking. Max 8.", missing: false))
    }

    func testACountThatDidNotComeIsSaidNotDrawnAsZero() {
        XCTAssertEqual(AdminJuniors.counts(session("s", signedUp: nil)), .init(line: "2 drop-ins waiting. Max 8.", missing: true))
        XCTAssertEqual(AdminJuniors.counts(AdminJuniorDay(classDate: "2027-01-18")), .init(line: "", missing: true))
        var noCap = session("s")
        noCap.capacity = nil
        XCTAssertTrue(AdminJuniors.counts(noCap).missing)
    }

    // MARK: - a session's page

    func testAClassLeavesWhenItEndsNotWhenItStarts() {
        let days = ["2027-01-11", "2027-01-18"].map { AdminJuniorDay(classDate: $0) }
        let during = Date(timeIntervalSince1970: 1_799_704_800 - 60)
        XCTAssertEqual(AdminJuniors.classesAhead(days, endTime: "17:00:00", now: during).count, 2)
        XCTAssertEqual(AdminJuniors.classesAhead(days, endTime: "17:00:00", now: now).map(\.classDate), ["2027-01-18"])
    }

    func testDropinsStillToComeStandFirst() {
        let rows = [dropin("Past", on: "2027-01-11", status: "approved"), dropin("Ava"), dropin("Ben")]
        XCTAssertEqual(AdminJuniors.dropinsInOrder(rows, endTime: "17:00:00", now: now).map(\.childFirstName), ["Ava", "Ben", "Past"])
    }

    func testAFailedRosterSaysSoAndTheRestStillDraws() async {
        let s = session("s"), row = dropin("Ava")
        var r = reads(s, dropins: [row])
        r.roster = { _ in throw Down() }
        let model = AdminJuniorSessionModel(session: s, reads: r)
        await model.load()
        XCTAssertFalse(model.loaded(.roster), "it would say nobody is signed up")
        XCTAssertEqual(model.loadLine(.roster), "Couldn't load who is signed up.")
        XCTAssertNil(model.loadLine(.dropins))
        XCTAssertEqual(model.dropins, [row])
        XCTAssertEqual(model.days.count, 1)
    }

    func testAFailedReloadKeepsTheChildren() async {
        let s = session("s"), net = Switch(), ava = signup("Ava")
        var r = reads(s)
        r.roster = { _ in if net.down { throw Down() }; return [ava] }
        let model = AdminJuniorSessionModel(session: s, reads: r)
        await model.load()
        net.down = true
        await model.load()
        XCTAssertEqual(model.roster, [ava])
        XCTAssertNotNil(model.loadLine(.roster))
    }

    func testThePageKeepsTheNewerOfTwoLoads() async {
        let s = session("s"), gate = Gate(), calls = Calls(), old = signup("Old"), new = signup("New")
        var r = reads(s)
        r.roster = { _ in
            if await calls.next() == 1 { await gate.pass(); return [old] }
            return [new]
        }
        let model = AdminJuniorSessionModel(session: s, reads: r)
        let first = Task { await model.load() }
        await calls.first()
        await model.load()
        await gate.open()
        await first.value
        XCTAssertEqual(model.roster.map(\.childFirstName), ["New"])
    }

    // MARK: - Approve and Decline

    func testTwoTapsSendOneAnswer() async {
        let s = session("s"), row = dropin("Ava"), sent = Calls()
        var r = reads(s, dropins: [row])
        r.decide = { _, _ in _ = await sent.next(); try await Task.sleep(for: .milliseconds(50)) }
        let model = AdminJuniorSessionModel(session: s, reads: r)
        await model.load()
        async let first: Void = model.answer(row, approve: true)
        async let second: Void = model.answer(row, approve: false)
        _ = await (first, second)
        let count = await sent.n
        XCTAssertEqual(count, 1)
        XCTAssertTrue(model.answering.isEmpty)
    }

    /// The reload after her answer fails, and a load from before it answers
    /// late: neither may offer the request again.
    func testAnAnsweredRequestStaysAnswered() async {
        let s = session("s"), row = dropin("Ava"), gate = Gate(), calls = Calls()
        var r = reads(s)
        r.dropins = { _ in
            switch await calls.next() {
            case 1: return [row]
            case 2: await gate.pass(); return [row]
            default: throw Down()
            }
        }
        let model = AdminJuniorSessionModel(session: s, reads: r)
        await model.load()
        XCTAssertTrue(model.canAnswer(model.dropins[0]))
        let late = Task { await model.load() }
        while await calls.n < 2 { await Task.yield() }
        await model.answer(row, approve: true)
        XCTAssertEqual(model.dropins[0].status, "approved")
        XCTAssertFalse(model.canAnswer(model.dropins[0]))
        await gate.open()
        await late.value
        XCTAssertEqual(model.dropins[0].status, "approved")
        XCTAssertNotNil(model.loadLine(.dropins))
    }

    func testARefusedAnswerSaysWhoAndLeavesTheRequest() async {
        let s = session("s"), row = dropin("Ava")
        var r = reads(s, dropins: [row])
        r.decide = { _, _ in throw PostgrestError(code: "P0001", message: "dropin_not_open") }
        let model = AdminJuniorSessionModel(session: s, reads: r)
        await model.load()
        await model.answer(row, approve: true)
        XCTAssertEqual(model.failures.lines.map(\.text), ["Ava Lee: That just changed. Here's the latest."])
        XCTAssertEqual(model.dropins[0].status, "requested")
    }

    /// A class that has started too, as on the laptop; never on a canceled session.
    func testApproveIsOfferedWhileItCanBeAnswered() {
        let row = dropin("Ava")
        let model = AdminJuniorSessionModel(session: session("s"), reads: reads(session("s")))
        XCTAssertTrue(model.canAnswer(row))
        XCTAssertTrue(model.canAnswer(dropin("Past", on: "2020-01-06")))
        XCTAssertFalse(model.canAnswer(dropin("Ben", status: "approved")))
        let off = AdminJuniorSessionModel(session: session("s", status: "canceled"), reads: reads(session("s")))
        XCTAssertFalse(off.canAnswer(row))
    }

    // MARK: - the words

    func testTheFeeInWords() {
        XCTAssertEqual(AdminJuniors.fee("not_charged", code: nil), "Fee: Not charged yet")
        XCTAssertEqual(AdminJuniors.fee("failed", code: "expired_card"), "Fee: Declined (Card expired)")
        XCTAssertEqual(AdminJuniors.fee("something_new", code: nil), "Fee: something new")
        XCTAssertNil(AdminJuniors.fee(nil, code: nil))
        var asked = dropin("Ava")
        asked.feeState = "not_charged"
        XCTAssertNil(AdminJuniors.fee(asked), "nothing is owed on a request")
        asked.status = "approved"
        XCTAssertEqual(AdminJuniors.fee(asked), "Fee: Not charged yet")
        var child = AdminJuniorSignup(id: UUID(), childFirstName: "Ava", childLastName: "Lee", status: "canceled", feeState: "not_charged")
        XCTAssertNil(AdminJuniors.fee(child), "she canceled before she was charged")
        child.feeState = "paid"
        XCTAssertEqual(AdminJuniors.fee(child), "Fee: Paid")
    }

    // MARK: - the rows as the server sends them

    /// Column names from 20261203000002, 20261223000010 and 20261223000013.
    func testTheRowsDecode() throws {
        func rows<T: Decodable>(_ json: String) throws -> [T] { try JSONDecoder().decode([T].self, from: Data(json.utf8)) }
        let id = "00000000-0000-0000-0000-000000000001"
        let sessions: [AdminJuniorSession] = try rows(#"""
        [{"id":"\#(id)","program_id":"\#(id)","program_name":"Red Dot","title":"","weekday":1,
          "first_date":"2027-01-11","last_date":"2027-03-08","start_time":"16:00:00","end_time":"17:00:00","capacity":8,
          "status":"draft","class_dates":["2027-01-11"],"days_off":["2027-01-18"],"signed_up":6,"dropins_requested":0}]
        """#)
        XCTAssertEqual(sessions[0].name, "Red Dot")
        XCTAssertEqual(AdminJuniors.whenLine(sessions[0]), "Mondays, 4:00 PM to 5:00 PM")
        XCTAssertEqual(AdminJuniors.datesLine(sessions[0]), "Jan 11 to Mar 8")
        XCTAssertFalse(AdminJuniors.counts(sessions[0]).missing)
        XCTAssertEqual(AdminJuniors.datesList("Days off", sessions[0].daysOff), "Days off: Jan 18")

        let days: [AdminJuniorDay] = try rows(#"""
        [{"class_date":"2027-01-11","starts_at":"2027-01-11T21:00:00+00:00","capacity":8,"signed_up":6,"cant_attend":1,
          "dropins_approved":2,"dropins_requested":3}]
        """#)
        XCTAssertEqual(AdminJuniors.counts(days[0]).line, "6 signed up, 1 can't attend, 2 drop-ins, 3 asking. Max 8.")

        let roster: [AdminJuniorSignup] = try rows(#"""
        [{"signup_id":"\#(id)","child_first_name":"Ava","child_last_name":"Lee","age":null,"parent_first_name":"Sarah",
          "parent_last_name":"Lee","parent_phone":null,"status":"in","was_member":true,"fee_state":"paid",
          "failure_code":null,"cant_attend":["2027-01-18","2027-01-25"],"no_shows":["2027-01-11"]}]
        """#)
        XCTAssertEqual(roster[0].wasMember, true)
        XCTAssertEqual(AdminJuniors.datesList("Can't attend", roster[0].cantAttend), "Can't attend: Jan 18, Jan 25")
        XCTAssertEqual(AdminJuniors.datesList("No-show", roster[0].noShows), "No-show: Jan 11")

        let dropins: [AdminDropinRequest] = try rows(#"""
        [{"dropin_id":"\#(id)","program_name":"Red Dot","class_date":"2027-01-11","starts_at":"2027-01-11T21:00:00+00:00",
          "child_first_name":"Ben","child_last_name":"Lee","age":5,"parent_first_name":"Sarah","parent_last_name":"Lee",
          "parent_phone":"704-555-0199","status":"approved","was_member":false,"no_show":true,"fee_state":"failed",
          "payment_id":"\#(id)","failure_code":"expired_card","walkin_note":"Left handed"}]
        """#)
        let d = dropins[0]
        XCTAssertEqual([d.parentPhone, d.feeState, d.failureCode, d.walkinNote], ["704-555-0199", "failed", "expired_card", "Left handed"])
        XCTAssertEqual([d.wasMember, d.noShow], [false, true])
        XCTAssertNotNil(d.paymentId)
    }
}
