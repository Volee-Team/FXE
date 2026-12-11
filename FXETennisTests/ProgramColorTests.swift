//
//  ProgramColorTests.swift
//  FXETennisTests
//
//  Decision 0065: a program's colour is the ball named in it. Expected values
//  are Tara's live program names of 2026-12-06, worked out by hand.
//

import XCTest
@testable import FXETennis

final class ProgramColorTests: XCTestCase {
    func testHerProgramNames() {
        XCTAssertEqual(ProgramColor.of("Red Dot Mondays"), .red)
        XCTAssertEqual(ProgramColor.of("Orange Dot Tuesdays"), .orange)
        XCTAssertEqual(ProgramColor.of("Recreational Yellow Thursdays"), .yellow)
        XCTAssertEqual(ProgramColor.of("Junior Elite Wednesdays"), .plain)
        XCTAssertEqual(ProgramColor.of("Elite Mondays"), .plain)
        XCTAssertEqual(ProgramColor.of("Winter Break - Mini Tennis Camp (Monday)"), .plain)
    }

    func testWholeWordsOnly() {
        // "Fred" and "Oranges" are not colours; case does not matter.
        XCTAssertEqual(ProgramColor.of("Fred's Group"), .plain)
        XCTAssertEqual(ProgramColor.of("Oranges"), .plain)
        XCTAssertEqual(ProgramColor.of("GREEN DOT"), .green)
    }

    func testYellowCarriesNavyText() {
        XCTAssertEqual(ProgramColor.yellow.text, Brand.navy)
        XCTAssertEqual(ProgramColor.orange.text, Brand.textOnNavy)
    }
}
