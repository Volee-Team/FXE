//
//  ClinicPageTests.swift
//  FXETennisTests
//
//  What the clinic page may claim about this player and this clinic. The
//  rules, not the code:
//
//    * Until the server has answered, "not registered" is not known, so
//      Register is not offered; a failed load does not make it known.
//    * No answer about the clinic keeps the copy on screen. An answer with no
//      clinic in it means it is no longer theirs to join: no action.
//    * When two loads overlap, the later request wins, whichever lands first.
//    * A refusal for a card opens the card step from every action here,
//      Message Tara included.
//

import XCTest
import Supabase
@testable import FXETennis

@MainActor
final class ClinicPageTests: XCTestCase {
    private let clinicId = UUID()

    private func clinic() -> ClinicPublic {
        let starts = Date().addingTimeInterval(86_400)
        return ClinicPublic(id: clinicId, name: "Evening Coed", audience: "coed", category: nil, description: nil,
                            startsAt: starts, endsAt: starts.addingTimeInterval(3600),
                            memberOpensAt: nil, publicOpensAt: nil, closesAt: nil, status: "published",
                            canceledAt: nil, memberPriceCents: 1800, nonmemberPriceCents: 2300, durationMinutes: 60)
    }

    private func spot(_ status: String) throws -> MyRegistration {
        try JSONDecoder().decode(MyRegistration.self, from: Data("""
        {"id":"\(UUID())","clinic_id":"\(clinicId)","player_id":"\(UUID())","status":"\(status)","paid":false}
        """.utf8))
    }

    private func reads(_ rows: [MyRegistration] = [], clinic: ClinicPublic?) -> ClinicDetailModel.Reads {
        ClinicDetailModel.Reads(registrations: { rows }, clinic: { _ in clinic }, approvals: { _ in [] }, messages: { _ in [] })
    }

    func testRegisterIsNotOfferedUntilTheServerHasAnswered() async {
        var answers = reads(clinic: clinic())
        answers.registrations = { throw URLError(.notConnectedToInternet) }
        let model = ClinicDetailModel(reads: answers)
        XCTAssertFalse(model.knowsRegistration)
        await model.load(clinicId: clinicId)
        XCTAssertFalse(model.knowsRegistration, "no signal is not 'not registered'")
        XCTAssertFalse(model.loaded, "coming back to the page must try again")
        XCTAssertTrue(model.loadFailed)
        XCTAssertEqual(model.notice, "Couldn't reach the server. Check your connection.")
    }

    func testTheSpotTheListKnewIsThereAtOnceAndSurvivesNoSignal() async throws {
        var answers = reads(clinic: clinic())
        answers.registrations = { throw URLError(.timedOut) }
        let model = ClinicDetailModel(registration: try spot("in"), reads: answers)
        XCTAssertTrue(model.knowsRegistration)
        await model.load(clinicId: clinicId)
        XCTAssertEqual(model.registration?.status, .in_)
    }

    func testAClinicNoLongerListedHasNoActionButNoAnswerKeepsIt() async {
        let gone = ClinicDetailModel(reads: reads(clinic: nil))
        await gone.load(clinicId: clinicId)
        XCTAssertTrue(gone.gone)

        var noAnswer = reads(clinic: nil)
        noAnswer.clinic = { _ in throw URLError(.timedOut) }
        let kept = ClinicDetailModel(reads: noAnswer)
        await kept.load(clinicId: clinicId)
        XCTAssertFalse(kept.gone)
        XCTAssertTrue(kept.knowsRegistration)
    }

    /// Approvals that could not be read are not "none", and what was known stays.
    func testAFailedReadOfTheApprovalsForgetsNothing() async {
        let me = UUID(), yes = LevelApproval(playerId: me, level: 3, status: "approved")
        var down = true
        var answers = reads(clinic: clinic())
        answers.approvals = { _ in if down { throw URLError(.timedOut) } else { return [yes] } }
        let model = ClinicDetailModel(reads: answers)
        await model.load(clinicId: clinicId, playerId: me)
        XCTAssertTrue(model.loaded)
        XCTAssertNil(model.levelApprovals)
        down = false
        await model.load(clinicId: clinicId)
        XCTAssertEqual(model.levelApprovals?.count, 1)
        down = true
        await model.load(clinicId: clinicId)
        XCTAssertEqual(model.levelApprovals?.count, 1)
    }

    /// Register is offered from `knowsRegistration` on, so the approvals must
    /// be in by then, or the button changes under a finger.
    func testTheApprovalsAreReadBeforeTheButtonIsDrawn() async {
        var answers = reads(clinic: clinic()), model: ClinicDetailModel?, knewTooSoon = false
        answers.approvals = { _ in knewTooSoon = model?.knowsRegistration ?? true; return [] }
        model = ClinicDetailModel(reads: answers)
        await model?.load(clinicId: clinicId, playerId: UUID())
        XCTAssertFalse(knewTooSoon)
        XCTAssertEqual(model?.knowsRegistration, true)
    }

    /// The first load is held until the second has landed.
    func testAnOlderAnswerDoesNotReplaceANewerOne() async throws {
        let old = try spot("pool"), new = try spot("in")
        let (gate, open) = AsyncStream<Void>.makeStream()
        var calls = 0
        var answers = reads(clinic: clinic())
        answers.registrations = {
            calls += 1
            if calls == 1 {
                for await _ in gate { break }
                return [old]
            }
            return [new]
        }
        let model = ClinicDetailModel(reads: answers)
        let first = Task { await model.load(clinicId: clinicId) }
        while calls == 0 { await Task.yield() }
        await model.load(clinicId: clinicId)
        XCTAssertEqual(model.registration?.status, .in_)
        open.yield(); open.finish()
        await first.value
        XCTAssertEqual(model.registration?.status, .in_, "the older answer landed last and must not win")
    }

    /// A push's reload keeps a refusal on screen, but not "couldn't load" over
    /// a page that has just loaded.
    func testAReloadThatWorksClearsOnlyTheFailedLoadsLine() async {
        var offline = true
        var answers = reads(clinic: clinic())
        answers.registrations = { if offline { throw URLError(.timedOut) } else { return [] } }
        let model = ClinicDetailModel(reads: answers)
        await model.load(clinicId: clinicId)
        XCTAssertNotNil(model.notice)
        offline = false
        await model.load(clinicId: clinicId, keepingNotice: true)
        XCTAssertNil(model.notice)

        // The action and the reload after it both met no signal: the line is
        // the action's, and stays.
        offline = true
        await model.act(clinicId: clinicId, { throw URLError(.timedOut) }, onChanged: {})
        offline = false
        await model.load(clinicId: clinicId, keepingNotice: true)
        XCTAssertEqual(model.notice, "Couldn't reach the server. Check your connection.")
    }

    /// request_late_spot refuses as register_for_clinic does.
    func testMessageTaraRefusedForACardOpensTheCardStep() async {
        for (code, gate) in [("card_required", SessionStore.Gate.card), ("card_declined", .cardDeclined)] {
            let model = ClinicDetailModel(reads: reads(clinic: clinic()))
            var opened: SessionStore.Gate?
            let failure = await model.act(clinicId: clinicId, {
                throw PostgrestError(code: "P0001", message: code)
            }, onChanged: {}, reopen: { opened = $0 })
            XCTAssertEqual(opened, gate, code)
            XCTAssertNotNil(failure?.notice, code)
            XCTAssertFalse(model.working)
        }
    }

    /// Home and Clinics open on the saved list; one whose clinics have all
    /// ended is not a list.
    func testASavedListThatHasAllEndedIsNotShown() {
        let now = Date()
        let c = clinic()
        var snapshot = Snapshot(userId: UUID(), savedAt: now)
        snapshot.clinics = [c]
        XCTAssertEqual(ClinicsViewModel.cached(snapshot, now: now)?.clinics.count, 1)
        XCTAssertNil(ClinicsViewModel.cached(snapshot, now: c.endsAt.addingTimeInterval(1)))
    }
}
