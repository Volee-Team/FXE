//
//  CardSavePollTests.swift
//  FXETennisTests
//
//  After Stripe's sheet says a card is saved, the app waits for the webhook's
//  summary (MVP audit 2026-09-27, item 4). The rule, written out here and not
//  read back from CardSavePoll: ask every 2 seconds, about 30 seconds in all,
//  stop the moment the card is there, treat a failed read (bad signal) as one
//  missed tick, and stop at once when the wait is cancelled. The clock is a
//  fake, so these run instantly and never depend on the network.
//

import XCTest
import Supabase
@testable import FXETennis

final class CardSavePollTests: XCTestCase {

    /// Counts what the wait did, instead of sleeping for real.
    private final class Recorder {
        var slept: [Duration] = []
        var reads = 0
    }

    func testStopsTheMomentTheCardArrives() async {
        let r = Recorder()
        let arrived = await CardSavePoll.waitForCard(
            sleep: { r.slept.append($0) },
            hasCard: { r.reads += 1; return r.reads == 3 })
        XCTAssertTrue(arrived)
        XCTAssertEqual(r.reads, 3, "no read after the card is there")
        XCTAssertEqual(r.slept, [.seconds(2), .seconds(2), .seconds(2)])
    }

    func testGivesUpAfterAboutThirtySeconds() async {
        let r = Recorder()
        let arrived = await CardSavePoll.waitForCard(
            sleep: { r.slept.append($0) },
            hasCard: { r.reads += 1; return false })
        XCTAssertFalse(arrived)
        XCTAssertEqual(r.reads, 15)
        XCTAssertEqual(r.slept.reduce(Duration.zero, +), .seconds(30))
    }

    func testAFailedReadIsOneMissedTickNotTheEnd() async {
        struct NoSignal: Error {}
        let r = Recorder()
        let arrived = await CardSavePoll.waitForCard(
            sleep: { r.slept.append($0) },
            hasCard: {
                r.reads += 1
                if r.reads < 5 { throw NoSignal() }
                return true
            })
        XCTAssertTrue(arrived)
        XCTAssertEqual(r.reads, 5)
    }

    func testACancelledWaitStopsWithoutAnotherRead() async {
        let r = Recorder()
        let arrived = await CardSavePoll.waitForCard(
            sleep: { d in
                r.slept.append(d)
                if r.slept.count == 2 { throw CancellationError() }
            },
            hasCard: { r.reads += 1; return false })
        XCTAssertFalse(arrived)
        XCTAssertEqual(r.reads, 1, "the read after a cancelled sleep never happens")
    }

    // MARK: which card counts as the new one

    /// `saved`: seconds, standing for the moment Stripe saved it.
    private func card(_ brand: String?, _ last4: String?, saved: Double? = nil, declined: Bool = false) -> Account {
        Account(id: UUID(), firstName: "Maria", lastName: "Alvarez", email: nil, phone: nil,
                accountType: "adult", role: "member", cardBrand: brand, cardLast4: last4,
                cardAddedAt: saved.map(Date.init(timeIntervalSince1970:)),
                cardDeclinedAt: declined ? Date(timeIntervalSince1970: 0) : nil)
    }

    /// Change card on a working card: the old card still showing is not the
    /// new one, and the same number with a new expiry is.
    func testChangingAWorkingCardWaitsForTheNewSave() {
        let old = card("visa", "4242", saved: 1)
        XCTAssertFalse(CardSavePoll.arrived(card("visa", "4242", saved: 1), replacing: old))
        XCTAssertTrue(CardSavePoll.arrived(card("visa", "4242", saved: 2), replacing: old), "a renewed card")
        XCTAssertTrue(CardSavePoll.arrived(card("mastercard", "1881", saved: 2), replacing: old))
    }

    func testAFirstCardAndAClearedDecline() {
        XCTAssertTrue(CardSavePoll.arrived(card("visa", "4242", saved: 1), replacing: card(nil, nil)))
        XCTAssertFalse(CardSavePoll.arrived(card(nil, nil), replacing: card(nil, nil)))
        // The same card saved again after a decline.
        let declined = card("visa", "4242", saved: 1, declined: true)
        XCTAssertTrue(CardSavePoll.arrived(card("visa", "4242", saved: 2), replacing: declined))
        XCTAssertFalse(CardSavePoll.arrived(declined, replacing: declined))
    }

    /// The column as `accounts` returns it.
    func testTheSaveTimeIsReadFromTheServer() throws {
        func account(_ added: String) throws -> Account {
            try PostgrestClient.Configuration.jsonDecoder.decode(Account.self, from: Data("""
            {"id":"\(UUID())","first_name":"Maria","last_name":"Alvarez","email":null,"phone":null,"account_type":"adult",
             "role":"member","card_brand":"visa","card_last4":"4242","card_added_at":\(added)}
            """.utf8))
        }
        XCTAssertEqual(try account(#""1970-01-01T00:01:00+00:00""#).cardAddedAt, Date(timeIntervalSince1970: 60))
        XCTAssertNil(try account("null").cardAddedAt)
    }
}
