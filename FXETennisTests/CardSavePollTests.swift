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

    private func card(_ brand: String?, _ last4: String?, declined: Bool = false) -> Account {
        Account(id: UUID(), firstName: "Maria", lastName: "Alvarez", email: nil, phone: nil,
                accountType: "adult", role: "member", cardBrand: brand, cardLast4: last4,
                cardDeclinedAt: declined ? Date(timeIntervalSince1970: 0) : nil)
    }

    /// Change card on a working card: the old digits still showing are not
    /// the new card.
    func testChangingAWorkingCardWaitsForTheNewDigits() {
        let old = card("visa", "4242")
        XCTAssertFalse(CardSavePoll.arrived(card("visa", "4242"), replacing: old))
        XCTAssertTrue(CardSavePoll.arrived(card("visa", "1881"), replacing: old))
        XCTAssertTrue(CardSavePoll.arrived(card("mastercard", "4242"), replacing: old))
    }

    func testAFirstCardAndAClearedDecline() {
        XCTAssertTrue(CardSavePoll.arrived(card("visa", "4242"), replacing: card(nil, nil)))
        XCTAssertTrue(CardSavePoll.arrived(card("visa", "4242"), replacing: nil))
        XCTAssertFalse(CardSavePoll.arrived(card(nil, nil), replacing: card(nil, nil)))
        // The same card saved again after a decline: the decline clearing is the news.
        XCTAssertTrue(CardSavePoll.arrived(card("visa", "4242"), replacing: card("visa", "4242", declined: true)))
        XCTAssertFalse(CardSavePoll.arrived(card("visa", "4242", declined: true), replacing: card("visa", "4242", declined: true)))
    }
}
