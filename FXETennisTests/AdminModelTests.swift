import XCTest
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
        XCTAssertTrue(model.takeChanged())
        XCTAssertFalse(model.takeChanged(), "told once")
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
        XCTAssertFalse(model.takeChanged())
        let again = await model.cancelClinic { throw refusal("already_canceled") }
        XCTAssertNil(again)
        XCTAssertTrue(model.takeChanged())
        let long = await model.cancelClinic { throw refusal("message_too_long") }
        XCTAssertEqual(long, "Keep the message under 500 characters.")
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

    // MARK: - a pro's week (assistant audit A13)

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
