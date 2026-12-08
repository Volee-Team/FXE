//
//  WaitlistPlaceTests.swift
//  FXETennisTests
//
//  Decision 0064: a player sees her own place on the Waitlist, "You're #2 on
//  the Waitlist", the members' site's words; never off the Waitlist, never
//  without a place (an older server sends none).
//

import XCTest
@testable import FXETennis

final class WaitlistPlaceTests: XCTestCase {
    private func decode(_ status: String, place: String) throws -> MyRegistration {
        let json = """
        {"id":"00000000-0000-0000-0000-0000000000A1","clinic_id":"00000000-0000-0000-0000-0000000000B1",
         "player_id":"00000000-0000-0000-0000-0000000000C1","status":"\(status)","paid":false\(place)}
        """
        return try JSONDecoder().decode(MyRegistration.self, from: Data(json.utf8))
    }

    func testOnTheWaitlistSheSeesHerPlace() throws {
        XCTAssertEqual(try decode("pool", place: #","waitlist_position":2"#).waitlistLine, "You're #2 on the Waitlist")
    }

    func testOffTheWaitlistNothing() throws {
        XCTAssertNil(try decode("in", place: #","waitlist_position":null"#).waitlistLine)
    }

    func testAnOlderServerSendsNoPlace() throws {
        XCTAssertNil(try decode("pool", place: "").waitlistLine)
    }
}
