import XCTest
import Supabase
@testable import FXETennis

/// Tara's list, her clinic page and the pro's week when a read or a tap fails:
/// a failed read must never look like an empty list, and nothing may show a
/// value that was not saved.
@MainActor
final class AdminModelTests: XCTestCase {
    private struct Down: Error {}
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Answers a read until switched off. A box, so one model can see a good
    /// load and then a failed one.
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

    /// Counts calls, so the first load can answer unlike the second.
    private actor Calls {
        private var n = 0
        func next() -> Int { n += 1; return n }
        /// The first load's read is out, so the next call is the second's.
        func first() async { while n == 0 { try? await Task.sleep(for: .milliseconds(5)) } }
    }

    private func wait(_ what: String, _ done: () -> Bool) async {
        for _ in 0..<1000 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(done(), what)
    }

    private func clinic(_ id: UUID = UUID(), startsIn hours: Double = 24, status: String = "published",
                        capacity: Int? = 8) -> ClinicAdmin {
        let starts = now.addingTimeInterval(hours * 3600)
        return ClinicAdmin(id: id, name: "Evening Coed", audience: "coed", category: "Clinic", startsAt: starts,
                           endsAt: starts.addingTimeInterval(3600), status: status, internalCapacity: capacity,
                           memberPriceCents: 1800, nonmemberPriceCents: 2300)
    }

    private func entry(_ clinic: UUID, status: RegistrationStatus = .in_, paid: Bool = false, noShow: Bool? = false,
                       charge: String? = nil, priceByHand: Bool? = nil) -> RosterEntry {
        RosterEntry(registration: RegistrationAdmin(
            id: UUID(), clinicId: clinic, playerId: UUID(), status: status, paid: paid, courtNumber: nil, noShow: noShow,
            lateCancel: nil, courtesyUsed: nil, cancelNote: nil, chargeStatus: charge, hasCard: true,
            priceSetByAdmin: priceByHand), player: nil)
    }

    // MARK: - her list (audit A6, C7)

    private func listReads(_ net: Switch, clinics: [ClinicAdmin]) -> AdminClinicsReads {
        @Sendable func answer<T>(_ value: T) throws -> T { if net.down { throw Down() }; return value }
        let id = clinics[0].id, now = now
        var r = AdminClinicsReads()
        r.clinics = { clinics }
        r.clinicsById = { _ in [] }
        r.counts = { ids in try answer(Dictionary(uniqueKeysWithValues: ids.map { ($0, RosterCounts(youreIn: 2, pool: 1)) })) }
        r.lateRequests = { try answer([LateRequest(id: UUID(), clinicId: id, playerId: UUID(), message: nil, status: "pending", createdAt: now)]) }
        r.notices = { try answer([]) }
        r.zelleAllowed = { try answer(false) }
        r.paymentsOn = { try answer(true) }
        r.moneyClinics = { try answer([MoneyClinic(clinicId: id, clinicName: "Evening Coed", startsAt: now, canceled: false, chargeableCount: 1)]) }
        r.declines = { try answer([]) }
        r.disputes = { try answer([MoneyDispute(paymentId: UUID(), clinicId: id, clinicName: "Evening Coed", clinicStartsAt: now,
                                                firstName: "Ann", lastName: "Lee", amountCents: 1800, reason: nil, status: "needs_response", respondBy: nil)]) }
        r.held = { try answer([]) }
        r.levels = { try answer([AdminLevelApproval(playerId: UUID(), firstName: "Ann", lastName: "Lee", adultRating: 3, level: 3.5, status: "requested", label: "3.5+")]) }
        r.programs = { try answer([]) }
        r.dropins = { try answer([]) }
        r.walkins = { try answer([]) }
        r.signups = { try answer([]) }
        return r
    }

    func testAFailedReadKeepsActionNeededAndSaysSo() async {
        let net = Switch()
        let model = AdminClinicsModel(reads: listReads(net, clinics: [clinic()]))
        await model.load(now: now)
        XCTAssertNil(model.loadLine)
        XCTAssertEqual(model.disputes.count, 1)
        net.down = true
        await model.load(now: now)
        XCTAssertEqual(model.loadLine, "Couldn't load everything.")
        XCTAssertEqual(model.disputes.count, 1)
        XCTAssertEqual(model.lateRequests.count, 1)
        XCTAssertEqual(model.levelRequests.count, 1)
        XCTAssertEqual(model.uncharged.count, 1)
        XCTAssertEqual(model.rosterCounts.values.first?.pool, 1)
    }

    func testAFailedFirstLoadDoesNotSayThereAreNone() async {
        var reads = listReads(Switch(), clinics: [clinic()])
        reads.clinics = { throw Down() }
        let model = AdminClinicsModel(reads: reads)
        await model.load(now: now)
        XCTAssertFalse(model.loaded)
        XCTAssertEqual(model.loadLine, "Couldn't load clinics.")
    }

    /// Every clinic ahead is counted, not the next twelve, and an older one
    /// that still owes a fee is read by its id so its row still opens.
    func testEveryClinicAheadIsCountedAndAnOwingOneIsFound() async {
        let old = clinic(startsIn: -24 * 30)
        let ahead = (1...20).map { clinic(startsIn: Double($0) * 24) }
        var reads = listReads(Switch(), clinics: ahead)
        let start = now
        reads.moneyClinics = { [MoneyClinic(clinicId: old.id, clinicName: "Old", startsAt: start, canceled: false, chargeableCount: 2)] }
        reads.clinicsById = { ids in ids == [old.id] ? [old] : [] }
        let model = AdminClinicsModel(reads: reads)
        await model.load(now: now)
        XCTAssertEqual(model.rosterCounts.count, 20)
        XCTAssertEqual(model.clinics.first?.id, old.id)
    }

    /// Two taps on one row send one answer; an answered row stays gone when
    /// the reload fails.
    func testTwoTapsSendOneAnswerAndItStaysAnswered() async {
        let net = Switch()
        let model = AdminClinicsModel(reads: listReads(net, clinics: [clinic()]))
        await model.load(now: now)
        let row = model.levelRequests[0].id
        var sent = 0
        net.down = true
        let work: () async throws -> Void = {
            sent += 1
            try await Task.sleep(for: .milliseconds(50))
            model.levelRequests.removeAll()
        }
        async let first: Void = model.answer(row, work)
        async let second: Void = model.answer(row, work)
        _ = await (first, second)
        XCTAssertEqual(sent, 1)
        XCTAssertTrue(model.levelRequests.isEmpty)
        XCTAssertTrue(model.answering.isEmpty)
    }

    // MARK: - her list: loads that overlap, and a slow read

    /// The first load answers after the second.
    func testManageKeepsTheNewerOfTwoLoads() async {
        let gate = Gate(), calls = Calls()
        let old = clinic(), new = clinic()
        var reads = listReads(Switch(), clinics: [old])
        reads.clinics = { if await calls.next() == 1 { await gate.pass(); return [old] }; return [new] }
        let model = AdminClinicsModel(reads: reads)
        let first = Task { await model.load(now: now) }
        await calls.first()
        await model.load(now: now)
        XCTAssertEqual(model.clinics.map(\.id), [new.id])
        await gate.open()
        await first.value
        XCTAssertEqual(model.clinics.map(\.id), [new.id])
    }

    /// A second load that fails at once does not throw the first one away.
    func testManageDrawsTheOlderLoadWhenTheNewerFailed() async {
        let gate = Gate(), calls = Calls(), c = clinic()
        var reads = listReads(Switch(), clinics: [c])
        reads.clinics = { if await calls.next() == 1 { await gate.pass(); return [c] }; throw Down() }
        let model = AdminClinicsModel(reads: reads)
        let first = Task { await model.load(now: now) }
        await calls.first()
        await model.load(now: now)
        XCTAssertEqual(model.loadLine, "Couldn't load clinics.")
        await gate.open()
        await first.value
        XCTAssertTrue(model.loaded)
        XCTAssertEqual(model.clinics.map(\.id), [c.id])
        XCTAssertNil(model.loadLine)
    }

    func testManageDrawsTheClinicsBeforeASlowRead() async {
        let gate = Gate(), c = clinic()
        var reads = listReads(Switch(), clinics: [c])
        reads.walkins = { await gate.pass(); return [] }
        let model = AdminClinicsModel(reads: reads)
        let load = Task { await model.load(now: now) }
        await wait("the clinics are drawn") { model.loaded }
        XCTAssertEqual(model.clinics.map(\.id), [c.id])
        XCTAssertTrue(model.uncharged.isEmpty, "no money row before its reads")
        await gate.open()
        await load.value
        XCTAssertEqual(model.uncharged.count, 1)
    }

    func testWalkInsReachActionNeeded() async throws {
        let json = #"""
        [{"walkin_id":"00000000-0000-0000-0000-000000000001","session_id":"00000000-0000-0000-0000-000000000002",
          "program_name":"Orange Dot","class_date":"2027-01-11","starts_at":"2027-01-11T21:00:00+00:00",
          "child_first_name":"Zoe","child_last_name":"Newkid","parent_name":"Pat Newkid","parent_phone":"704-555-0199",
          "note":null,"added_by_name":"Sam Pro","added_at":"2027-01-11T21:05:00+00:00"}]
        """#
        let zoe = try JSONDecoder().decode([AdminWalkin].self, from: Data(json.utf8))
        var reads = listReads(Switch(), clinics: [clinic()])
        reads.walkins = { zoe }
        let model = AdminClinicsModel(reads: reads)
        await model.load(now: now)
        XCTAssertEqual(model.walkins.count, 1)
    }

    /// Decision 0073: only a sign-up still waiting is hers to answer, a no
    /// she gave is not asked again, and a failed read keeps what was there.
    func testSignupsWaitingReachActionNeeded() async throws {
        func row(_ n: Int, _ first: String, _ status: String, _ signedUp: Int) -> String {
            #"{"signup_id":"00000000-0000-0000-0000-00000000000\#(n)","session_id":"00000000-0000-0000-0000-000000000009","program_name":"Junior Elite","title":"","weekday":1,"start_time":"17:00:00","first_date":"2027-01-04","last_date":"2027-03-08","child_id":"00000000-0000-0000-0000-000000000008","child_first_name":"\#(first)","child_last_name":"Cole","age":9,"parent_account_id":"00000000-0000-0000-0000-000000000007","parent_first_name":"Dana","parent_last_name":"Cole","parent_phone":null,"status":"\#(status)","requested_at":"2026-12-27T18:05:00+00:00","decided_at":null,"signed_up":\#(signedUp),"capacity":8}"#
        }
        let json = "[" + [row(1, "Ava", "requested", 6), row(2, "Ben", "declined", 6), row(3, "Cal", "requested", 8)].joined(separator: ",") + "]"
        let all = try JSONDecoder().decode([AdminSignupRequest].self, from: Data(json.utf8))
        let net = Switch()
        var reads = listReads(net, clinics: [clinic()])
        reads.signups = { if net.down { throw Down() }; return all }
        let model = AdminClinicsModel(reads: reads)
        await model.load(now: now)
        XCTAssertEqual(model.signupRequests.map(\.childFirstName), ["Ava", "Cal"])
        XCTAssertEqual(all[0].line, "Ava Cole (9) signed up for Junior Elite")
        XCTAssertEqual(all[0].sessionLine, "Mondays at 5:00 PM, starting Jan 4. 6 of 8 signed up.")
        XCTAssertEqual(all[0].parentName, "Dana Cole")
        XCTAssertEqual(all.map(\.isFull), [false, false, true])
        XCTAssertEqual(all[2].fullQuestion, "Are you sure you want to approve Cal Cole? This session is full (8/8).")
        net.down = true
        await model.load(now: now)
        XCTAssertEqual(model.signupRequests.count, 2)
        XCTAssertEqual(model.loadLine, "Couldn't load everything.")
    }

    /// One place left and three waiting, one in another session. Her yes to
    /// the first fills it, and the second row must know before any reload:
    /// here the reload fails. A no fills nothing, and a yes the server
    /// refused changes nothing.
    func testAYesFillsTheSessionForTheRowsStillWaiting() async throws {
        func row(_ n: Int, _ session: Int, _ signedUp: Int) -> String {
            #"{"signup_id":"00000000-0000-0000-0000-00000000000\#(n)","session_id":"00000000-0000-0000-0000-0000000000a\#(session)","program_name":"Junior Elite","weekday":1,"start_time":"17:00:00","first_date":"2027-01-04","child_first_name":"Kid\#(n)","child_last_name":"Cole","age":9,"parent_first_name":"Dana","parent_last_name":"Cole","status":"requested","signed_up":\#(signedUp),"capacity":8}"#
        }
        let json = "[" + [row(1, 1, 7), row(2, 1, 7), row(3, 1, 7), row(4, 2, 7)].joined(separator: ",") + "]"
        let all = try JSONDecoder().decode([AdminSignupRequest].self, from: Data(json.utf8))
        let net = Switch()
        let refuse = Switch()
        var reads = listReads(net, clinics: [clinic()])
        reads.signups = { if net.down { throw Down() }; return all }
        reads.decideSignup = { _, _ in if refuse.down { throw Down() } }
        let model = AdminClinicsModel(reads: reads)
        await model.load(now: now)
        net.down = true

        await model.answer(all[2], approve: false)
        XCTAssertEqual(model.signupRequests.map(\.signedUp), [7, 7, 7], "a no fills nothing")
        refuse.down = true
        await model.answer(all[0], approve: true)
        XCTAssertEqual(model.signupRequests.map(\.signedUp), [7, 7, 7], "a refused yes fills nothing")
        refuse.down = false
        await model.answer(all[0], approve: true)
        XCTAssertEqual(model.signupRequests.map(\.childFirstName), ["Kid2", "Kid4"])
        XCTAssertEqual(model.signupRequests.map(\.isFull), [true, false], "the same session is full, the other is not")
    }

    // MARK: - her clinic page: loads that overlap, and a slow read

    private func fee(_ e: RosterEntry, cents: Int = 1800) -> FeeDue {
        try! JSONDecoder().decode(FeeDue.self, from: Data(
            #"{"registration_id":"\#(e.id)","kind":"clinic","amount_cents":\#(cents),"state":"not_charged","has_card":true}"#.utf8))
    }

    /// The same row after its charge was sent.
    private func charged(_ e: RosterEntry) -> RosterEntry {
        let r = e.registration
        return RosterEntry(registration: RegistrationAdmin(
            id: r.id, clinicId: r.clinicId, playerId: r.playerId, status: r.status, paid: r.paid, courtNumber: nil, noShow: r.noShow,
            lateCancel: nil, courtesyUsed: nil, cancelNote: nil, chargeStatus: "pending", hasCard: true), player: nil)
    }

    func testThePageKeepsTheNewerOfTwoLoads() async {
        let gate = Gate(), calls = Calls(), c = clinic()
        let old = entry(c.id, status: .pool), new = entry(c.id)
        var reads = pageReads(Switch(), c, roster: [])
        reads.roster = { _ in if await calls.next() == 1 { await gate.pass(); return [old] }; return [new] }
        let model = AdminClinicModel(clinic: c, reads: reads)
        let first = Task { await model.load() }
        await calls.first()
        await model.load()
        await gate.open()
        await first.value
        XCTAssertEqual(model.roster.map(\.id), [new.id])
    }

    func testThePageDrawsTheOlderLoadWhenTheNewerFailed() async {
        let gate = Gate(), calls = Calls(), c = clinic(), ken = entry(c.id)
        var reads = pageReads(Switch(), c, roster: [])
        reads.roster = { _ in if await calls.next() == 1 { await gate.pass(); return [ken] }; throw Down() }
        let model = AdminClinicModel(clinic: c, reads: reads)
        let first = Task { await model.load() }
        await calls.first()
        await model.load()
        XCTAssertFalse(model.loaded)
        XCTAssertEqual(model.loadLine, "Couldn't load the roster.")
        await gate.open()
        await first.value
        XCTAssertTrue(model.loaded)
        XCTAssertEqual(model.roster.map(\.id), [ken.id])
        XCTAssertNil(model.loadLine)
    }

    /// The roster is there at once; Charge, and the count that needs the
    /// guests, wait for their own reads.
    func testTheRosterIsDrawnBeforeASlowRead() async {
        let gate = Gate(), c = clinic(startsIn: -3), ken = entry(c.id)
        let due = fee(ken)
        var reads = pageReads(Switch(), c, roster: [ken])
        reads.feesDue = { _ in await gate.pass(); return [due] }
        let model = AdminClinicModel(clinic: c, reads: reads)
        let load = Task { await model.load() }
        await wait("the roster is drawn") { model.loaded }
        XCTAssertEqual(model.youreIn.count, 1)
        XCTAssertTrue(model.feesDue.isEmpty)
        await wait("the guests are counted") { model.countsKnown }
        XCTAssertEqual(model.taken, 2)
        XCTAssertTrue(model.feesDue.isEmpty)
        await gate.open()
        await load.value
        XCTAssertEqual(model.feesDue.count, 1)
    }

    /// 1 player and 1 guest in a clinic of 2. Until the guests are here it
    /// looks like 1 of 2, and Move In would not ask.
    func testTheCountWaitsForTheGuests() async {
        let gate = Gate(), c = clinic(capacity: 2)
        var reads = pageReads(Switch(), c, roster: [entry(c.id)])
        let guest = ClinicGuest(id: UUID(), clinicId: c.id, firstName: "Gia", lastName: "X", courtNumber: nil)
        reads.guests = { _ in await gate.pass(); return [guest] }
        let model = AdminClinicModel(clinic: c, reads: reads)
        let load = Task { await model.load() }
        await wait("the roster is drawn") { model.loaded }
        XCTAssertFalse(model.countsKnown)
        await gate.open()
        await load.value
        XCTAssertTrue(model.countsKnown)
        XCTAssertTrue(model.isFull)
    }

    /// The cancel may have gone through: the page is read again.
    func testALostCancelReadsThePageAgain() async {
        let c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), clinic(c.id, status: "canceled"), roster: []))
        _ = await model.cancelClinic { throw URLError(.timedOut) }
        await wait("read again") { model.clinic.isCanceled }
    }

    /// Ken was charged on the laptop. The new roster is here and the new fees
    /// are not: his old Charge button goes, Ann's stays.
    func testChargeLeavesARowThatChangedBeforeItsFeesAreRead() async {
        let gate = Gate(), calls = Calls(), c = clinic(startsIn: -3)
        let ken = entry(c.id), ann = entry(c.id), kenNow = charged(ken)
        let both = [fee(ken), fee(ann)]
        var reads = pageReads(Switch(), c, roster: [])
        let rosters = Calls()
        reads.roster = { _ in await rosters.next() == 1 ? [ken, ann] : [kenNow, ann] }
        reads.feesDue = { _ in if await calls.next() > 1 { await gate.pass() }; return both }
        let model = AdminClinicModel(clinic: c, reads: reads)
        await model.load()
        XCTAssertEqual(model.feesDue.count, 2)
        let load = Task { await model.load() }
        await wait("the new roster is drawn") { model.roster.contains { $0.registration.chargeStatus == "pending" } }
        XCTAssertEqual(Array(model.feesDue.keys), [ann.id])
        await gate.open()
        await load.value
    }

    /// Fees read before the roster on screen could name someone charged since.
    func testFeesOlderThanTheRosterAreNotDrawn() async {
        let gate = Gate(), calls = Calls(), c = clinic(startsIn: -3)
        let ken = entry(c.id), kenNow = charged(ken), due = fee(ken)
        let rosters = Calls()
        var reads = pageReads(Switch(), c, roster: [])
        reads.roster = { _ in await rosters.next() == 1 ? [ken] : [kenNow] }
        reads.feesDue = { _ in if await calls.next() == 1 { await gate.pass(); return [due] }; throw Down() }
        let model = AdminClinicModel(clinic: c, reads: reads)
        let first = Task { await model.load() }
        await wait("the first roster is drawn") { model.loaded }
        await calls.first()
        await model.load()
        await gate.open()
        await first.value
        XCTAssertTrue(model.feesDue.isEmpty)
        XCTAssertEqual(model.loadLine, "Couldn't load charges.")
    }

    /// The one read whose old answer is not kept: a Charge button may stand
    /// on someone charged since.
    func testChargeGoesWhenTheChargesCannotBeRead() async {
        let calls = Calls(), c = clinic(startsIn: -3), ken = entry(c.id), due = fee(ken)
        var reads = pageReads(Switch(), c, roster: [ken])
        reads.feesDue = { _ in if await calls.next() == 1 { return [due] }; throw Down() }
        let model = AdminClinicModel(clinic: c, reads: reads)
        await model.load()
        XCTAssertEqual(model.feesDue.count, 1)
        await model.load()
        XCTAssertTrue(model.feesDue.isEmpty)
        XCTAssertEqual(model.loadLine, "Couldn't load charges.")
    }

    /// What a row owes was read before the tap on it, and what everyone owes
    /// before a new price: neither stands while the reload is out.
    func testChargeGoesAtOnceAfterItsOwnTap() async {
        let gate = Gate(), rosters = Calls(), c = clinic(startsIn: -3), ken = entry(c.id), ann = entry(c.id)
        let both = [fee(ken), fee(ann)]
        var reads = pageReads(Switch(), c, roster: [])
        reads.roster = { _ in if await rosters.next() > 1 { await gate.pass() }; return [ken, ann] }
        reads.feesDue = { _ in both }
        let model = AdminClinicModel(clinic: c, reads: reads)
        await model.load()
        let charge = Task { await model.perform(ken.id) {} }
        await wait("Ken's goes") { model.feesDue.count == 1 }
        XCTAssertNotNil(model.feesDue[ann.id])
        let price = Task { await model.perform(c.id) { throw URLError(.timedOut) } }
        await wait("a price that may have saved clears all") { model.feesDue.isEmpty }
        await gate.open()
        await charge.value
        await price.value
        XCTAssertEqual(model.feesDue.count, 2)
    }

    /// A load sent before a tap answers after it: it still shows the row as
    /// it was, so it does not draw.
    func testALoadFromBeforeAChangeIsNotDrawn() async {
        let gate = Gate(), rosters = Calls(), c = clinic(), before = entry(c.id, status: .pool)
        var reads = pageReads(Switch(), c, roster: [])
        reads.roster = { _ in if await rosters.next() == 1 { await gate.pass(); return [before] }; throw Down() }
        let model = AdminClinicModel(clinic: c, reads: reads)
        let first = Task { await model.load() }
        await rosters.first()
        await model.perform(before.id) {}
        await gate.open()
        await first.value
        XCTAssertTrue(model.roster.isEmpty)
    }

    // MARK: - telling the list behind

    /// Back before the answer: the list hears when it lands.
    func testAChangeThatLandsAfterThePageClosedIsTold() async {
        let gate = Gate(), c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: []))
        var told = 0
        let cancel = Task { await model.cancelClinic { await gate.pass() } }
        await wait("the cancel is out") { !model.busy.isEmpty }
        model.closed { told += 1 }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(told, 0)
        await gate.open()
        _ = await cancel.value
        await wait("told") { told == 1 }
    }

    /// Told once per change, at the close; a refusal changed nothing, a lost
    /// answer may have.
    func testTheListIsToldAtTheCloseUnlessRefused() async {
        let c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: []))
        var told = 0
        func close() async {
            model.closed { told += 1 }
            try? await Task.sleep(for: .milliseconds(30))
            model.opened()
        }
        await model.perform(c.id) { throw refusal("invalid_price") }
        await close()
        XCTAssertEqual(told, 0)
        await model.perform(c.id) { throw URLError(.timedOut) }
        XCTAssertEqual(told, 0, "not while the page is open")
        await close()
        XCTAssertEqual(told, 1)
        await close()
        XCTAssertEqual(told, 1, "once")
    }

    func testAGuestsFailureOutlivesTheNextGuest() async {
        let c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: []))
        await model.addGuest(first: "Bob", last: "Lee") { _, _, _ in throw URLError(.notConnectedToInternet) }
        await model.addGuest(first: "Ann ", last: "Fox") { _, first, _ in XCTAssertEqual(first, "Ann") }
        XCTAssertEqual(model.failures.lines.map(\.text), ["Bob Lee: Couldn't reach the server. Check your connection."])
        await model.addGuest(first: "bob", last: "Lee") { _, _, _ in }
        XCTAssertTrue(model.failures.lines.isEmpty, "Bob went through")
        await model.addGuest(first: " ", last: "Lee") { _, _, _ in XCTFail("sent without a first name") }
        XCTAssertEqual(model.failures.lines.map(\.text), ["Enter a first and last name."])
    }

    // MARK: - her clinic page

    private func pageReads(_ net: Switch, _ c: ClinicAdmin, roster: [RosterEntry]) -> AdminClinicReads {
        @Sendable func answer<T>(_ value: T) throws -> T { if net.down { throw Down() }; return value }
        let now = now
        var r = AdminClinicReads()
        r.roster = { _ in try answer(roster) }
        r.clinic = { _ in try answer(c) }
        r.guests = { _ in try answer([ClinicGuest(id: UUID(), clinicId: c.id, firstName: "Gia", lastName: "X", courtNumber: nil)]) }
        r.rounds = { _ in try answer([]) }
        r.lateRequests = { id in try answer([LateRequest(id: UUID(), clinicId: id, playerId: UUID(), message: nil, status: "pending", createdAt: now)]) }
        r.players = { _ in try answer([]) }
        r.history = { _ in try answer([]) }
        r.feesDue = { _ in try answer([]) }
        r.zelleAllowed = { try answer(true) }
        r.cutoffHours = { try answer(5) }
        return r
    }

    func testAFailedReloadKeepsThePageAndSaysSo() async {
        let net = Switch(), c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(net, c, roster: [entry(c.id)]))
        await model.load()
        XCTAssertNil(model.loadLine)
        XCTAssertEqual(model.taken, 2)
        net.down = true
        await model.load()
        XCTAssertEqual(model.loadLine, "Couldn't load everything.")
        XCTAssertEqual(model.taken, 2)
        XCTAssertEqual(model.lateRequests.count, 1)
        XCTAssertTrue(model.zelleAllowed)
        XCTAssertEqual(model.cutoffHours, 5)
    }

    /// Move In or Invite by her setting, never a 3 written on the page: 11 PM
    /// for a 3 AM start is four hours, and pageReads' cutoff is five.
    func testHerWaitlistButtonFollowsHerCutoff() async {
        let c = clinic(startsIn: 24), late = c.startsAt.addingTimeInterval(-4 * 3600)
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: []))
        await model.load()
        XCTAssertFalse(model.movesIn(now: late), "inside her cutoff it is an invitation")
        XCTAssertTrue(model.movesIn(now: late.addingTimeInterval(-2 * 3600)))
    }

    /// Someone whose status this version cannot read is in none of the four
    /// lists, so the page says something is missing.
    func testARowThisVersionCannotReadIsSaid() async {
        let c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: [entry(c.id), entry(c.id, status: .unknown)]))
        await model.load()
        XCTAssertEqual(model.youreIn.count, 1)
        XCTAssertEqual(model.loadLine, "Couldn't load everything.")
    }

    func testAFailedFirstLoadDoesNotSayNobodyIsIn() async {
        let net = Switch(), c = clinic()
        net.down = true
        let model = AdminClinicModel(clinic: c, reads: pageReads(net, c, roster: []))
        await model.load()
        XCTAssertFalse(model.loaded)
        XCTAssertNotNil(model.loadLine)
    }

    /// One row going through does not wipe why another did not.
    func testChargingTheNextPlayerKeepsTheLastFailure() async {
        let net = Switch(), c = clinic(startsIn: -3)
        let model = AdminClinicModel(clinic: c, reads: pageReads(net, c, roster: []))
        await model.perform(UUID(), who: "Ken") { throw refusal("no_card_on_file") }
        await model.perform(UUID(), who: "Ann") {}
        XCTAssertEqual(model.failures.lines.map(\.text), ["Ken: No card on file for that player."])
    }

    func testTwoTapsOnOneRowRunOnce() async {
        let c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: []))
        let row = UUID()
        var runs = 0
        let work: () async throws -> Void = { runs += 1; try await Task.sleep(for: .milliseconds(50)) }
        async let first: Void = model.perform(row, work)
        async let second: Void = model.perform(row, work)
        _ = await (first, second)
        XCTAssertEqual(runs, 1)
    }

    /// The price line shows what is saved: the new price once it saved even
    /// when the reload fails, the old one when the save did not go through.
    func testThePriceShownIsThePriceSaved() async {
        let net = Switch(), c = clinic()
        net.down = true
        let model = AdminClinicModel(clinic: c, reads: pageReads(net, c, roster: []))
        await model.perform(c.id, saved: { $0.memberPriceCents = 2500 }) { throw refusal("invalid_price") }
        XCTAssertEqual(model.clinic.memberPriceCents, 1800)
        await model.perform(c.id, saved: { $0.memberPriceCents = 2500 }) {}
        XCTAssertEqual(model.clinic.memberPriceCents, 2500)
    }

    /// Decision 0072: the server says full, nobody moves and nothing reads as
    /// a failure; the question stands until she answers, and her yes is the
    /// only call that carries one.
    func testALateRequestOnAFullClinicAsksThenGoesThrough() async {
        let c = clinic(), request = UUID()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: []))
        var sent: [Bool] = []
        let server: (UUID, Bool) async throws -> Void = { id, yes in
            XCTAssertEqual(id, request)
            sent.append(yes)
            if !yes { throw PostgrestError(detail: nil, hint: "12/12", code: "P0001", message: "clinic_full") }
        }
        await model.approveLate(request, name: "Jane Doe", server)
        XCTAssertEqual(sent, [false])
        XCTAssertEqual(model.lateFull?.id, request)
        XCTAssertEqual(model.lateFull?.name, "Jane Doe")
        XCTAssertEqual(model.lateFull?.question, "Are you sure you want to add Jane Doe? Your clinic is full (12/12).")
        XCTAssertTrue(model.failures.lines.isEmpty)
        await model.approveLate(request, name: "Jane Doe", evenIfFull: true, server)
        XCTAssertEqual(sent, [false, true])
        XCTAssertNil(model.lateFull)
        XCTAssertTrue(model.failures.lines.isEmpty)
    }

    /// Slow signal: her yes, tapped the moment the question shows, is sent
    /// even if the page is still reloading behind it.
    func testAYesToTheFullQuestionIsNeverDropped() async {
        let gate = Gate(), calls = Calls(), c = clinic(), request = UUID()
        var reads = pageReads(Switch(), c, roster: [])
        reads.roster = { _ in if await calls.next() == 1 { await gate.pass() }; return [] }
        let model = AdminClinicModel(clinic: c, reads: reads)
        var sent: [Bool] = []
        let server: (UUID, Bool) async throws -> Void = { _, yes in
            sent.append(yes)
            if !yes { throw PostgrestError(detail: nil, hint: "12/12", code: "P0001", message: "clinic_full") }
        }
        let first = Task { await model.approveLate(request, name: "Jane Doe", server) }
        let yes = Task {
            await wait("the question is up") { model.lateFull != nil }
            await model.approveLate(request, name: "Jane Doe", evenIfFull: true, server)
        }
        await calls.first()
        try? await Task.sleep(for: .milliseconds(100))
        await gate.open()
        await first.value
        await yes.value
        XCTAssertEqual(sent, [false, true])
        XCTAssertNil(model.lateFull)
    }

    func testAnyOtherRefusalOfALateRequestIsSaidWithNoQuestion() async {
        let c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: []))
        await model.approveLate(UUID(), name: "Jane Doe") { _, _ in throw refusal("request_not_pending") }
        XCTAssertNil(model.lateFull)
        XCTAssertEqual(model.failures.lines.map(\.text), ["Jane Doe: That just changed. Here's the latest."])
    }

    /// Capacity raised on the laptop reaches the full question (audit A20).
    func testThePageUsesTheClinicAsItIsNow() async {
        let opened = clinic(capacity: 1)
        let model = AdminClinicModel(clinic: opened, reads: pageReads(Switch(), clinic(opened.id, capacity: 12), roster: [entry(opened.id)]))
        XCTAssertEqual(model.clinic.internalCapacity, 1)
        await model.load()
        XCTAssertFalse(model.isFull)
    }

    /// A cancel whose answer was lost is refused the second time: it is done.
    func testCancelingTwiceIsDone() async {
        let c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: []))
        let lost = await model.cancelClinic { throw URLError(.timedOut) }
        XCTAssertEqual(lost, "Couldn't reach the server. Check your connection.")
        XCTAssertTrue(model.changed, "it may have gone through")
        let again = await model.cancelClinic { throw refusal("already_canceled") }
        XCTAssertNil(again)
        XCTAssertTrue(model.changed)
        let long = await model.cancelClinic { throw refusal("message_too_long") }
        XCTAssertEqual(long, "Keep the message under 500 characters.")
    }

    /// nil means canceled, and closes the page: never while something else
    /// is on its way and nothing was sent.
    func testACancelThatWasNotSentIsNotDone() async {
        let gate = Gate(), c = clinic()
        let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: []))
        let price = Task { await model.perform(c.id) { await gate.pass() } }
        await wait("the price is out") { !model.busy.isEmpty }
        let line = await model.cancelClinic { XCTFail("sent") }
        XCTAssertEqual(line, "That didn't go through.")
        await gate.open()
        await price.value
    }

    func testCameAndNoShowWaitForTheStart() {
        let c = clinic(startsIn: 1)
        let model = AdminClinicModel(clinic: c)
        XCTAssertFalse(model.hasStarted(now: now))
        XCTAssertTrue(model.hasStarted(now: c.startsAt))
    }

    func testTheRainQuestionSaysWhoItWillNotTouch() async {
        let c = clinic(startsIn: -3)
        func question(_ roster: [RosterEntry]) async -> String {
            let model = AdminClinicModel(clinic: c, reads: pageReads(Switch(), c, roster: roster))
            await model.load()
            return model.rainQuestion
        }
        let plain = "Charge everyone who came half for Evening Coed? No-shows and late cancels still pay in full."
        // A failed charge can still be repriced; a no-show was never halved.
        let open = await question([entry(c.id), entry(c.id, charge: "failed"), entry(c.id, noShow: true, charge: "succeeded")])
        XCTAssertEqual(open, plain)
        let one = await question([entry(c.id), entry(c.id, charge: "succeeded")])
        XCTAssertEqual(one, plain + " 1 player already charged, paid or priced by hand won't change.")
        let three = await question([entry(c.id, charge: "pending"), entry(c.id, paid: true), entry(c.id, priceByHand: true)])
        XCTAssertEqual(three, plain + " 3 players already charged, paid or priced by hand won't change.")
    }

    // MARK: - a player's page

    func testTheMemberSwitchShowsWhatSaved() async {
        var told = 0
        let model = PlayerPageModel(isMember: true, isActive: true) { told += 1 }
        func tap(_ on: Bool, _ error: Error?, truth: Bool?) async {
            model.setMember(on, save: { if let error { throw error } }, truth: { truth })
            await wait("answered") { !model.busy }
        }
        // Refused, and nothing could be read back.
        await tap(false, refusal("not_authorized"), truth: nil)
        XCTAssertTrue(model.isMember.shown)
        XCTAssertEqual(model.said?.failed, true)
        XCTAssertEqual(told, 0)
        // The answer was lost, and it had not gone through.
        await tap(false, URLError(.timedOut), truth: true)
        XCTAssertTrue(model.isMember.shown)
        XCTAssertEqual(model.said?.text, "Couldn't reach the server. Check your connection.")
        // The answer was lost, but it had: saved, and the list behind hears.
        await tap(false, URLError(.timedOut), truth: false)
        XCTAssertFalse(model.isMember.shown)
        XCTAssertEqual(model.said, .init(card: .switches, text: "Saved.", failed: false))
        XCTAssertEqual(told, 1)
        await tap(true, nil, truth: nil)
        XCTAssertTrue(model.isMember.shown)
        XCTAssertTrue(model.isActive.shown, "the other switch is not touched")
        XCTAssertEqual(told, 2)
    }

    // MARK: - a pro's week (assistant audit A13)

    /// The adults are there before a slow juniors read, and an older load
    /// still draws when the newer one failed.
    func testTheAdultWeekDoesNotWaitAndSurvivesAFailedNewerLoad() async {
        let gate = Gate(), calls = Calls(), start = now
        let row = ProTodayRow(clinicId: UUID(), clinicName: "Drill", startsAt: start, endsAt: start.addingTimeInterval(3600),
                              registrationId: nil, firstName: nil, lastName: nil, courtNumber: nil, noShow: nil)
        var reads = ProWeekReads()
        reads.week = { [row] }
        reads.juniors = { await gate.pass(); return [] }
        reads.cutoffHours = { 3 }
        let slow = ProTodayModel(reads: reads)
        let load = Task { await slow.load(now: now) }
        await wait("the adults are drawn") { !slow.days.isEmpty }
        await gate.open()
        await load.value

        let late = Gate()
        reads.juniors = { [] }
        reads.week = { if await calls.next() == 1 { await late.pass(); return [row] }; throw Down() }
        let model = ProTodayModel(reads: reads)
        let first = Task { await model.load(now: now) }
        await calls.first()
        await model.load(now: now)
        XCTAssertEqual(model.loadLine, "Couldn't load clinics.")
        await late.open()
        await first.value
        XCTAssertEqual(model.days.flatMap(\.clinics).map(\.name), ["Drill"])
        XCTAssertNil(model.loadLine)
    }

    func testTheAdultWeekStaysWhenTheJuniorsFail() async {
        let start = now
        let row = ProTodayRow(clinicId: UUID(), clinicName: "Drill", startsAt: start, endsAt: start.addingTimeInterval(3600),
                              registrationId: nil, firstName: nil, lastName: nil, courtNumber: nil, noShow: nil)
        var reads = ProWeekReads()
        reads.week = { [row] }
        reads.juniors = { throw Down() }
        reads.cutoffHours = { 3 }
        let model = ProTodayModel(reads: reads)
        await model.load(now: now)
        XCTAssertEqual(model.days.flatMap(\.clinics).map(\.name), ["Drill"])
        XCTAssertEqual(model.loadLine, "Couldn't load juniors.")
    }

    func testNoClinicsThisWeekNeedsBothAnswers() async {
        let juniors = Switch()
        juniors.down = true
        var reads = ProWeekReads()
        reads.week = { [] }
        reads.juniors = { if juniors.down { throw Down() }; return [] }
        reads.cutoffHours = { 3 }
        let model = ProTodayModel(reads: reads)
        await model.load(now: now)
        XCTAssertFalse(model.isEmpty)
        juniors.down = false
        await model.load(now: now)
        XCTAssertTrue(model.isEmpty)
        XCTAssertNil(model.loadLine)
    }
}
