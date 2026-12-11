//
//  AppVersionTests.swift
//  The required-update gate's comparison (20261130000005): number by
//  number, a missing part is 0, and anything that is not a version blocks
//  nobody. Expected values from the rule, by hand.
//

import XCTest
@testable import FXETennis

final class AppVersionTests: XCTestCase {

    private func required(_ current: String?, _ minimum: String?) -> Bool {
        AppVersion.updateRequired(current: current, minimum: minimum)
    }

    func testEqualIsNotBlocked() {
        XCTAssertFalse(required("1.0.5", "1.0.5"))
        XCTAssertFalse(required("1.0.0", "1.0.0"))
    }

    func testOlderIsBlocked() {
        XCTAssertTrue(required("1.0.5", "1.0.6"))
        XCTAssertTrue(required("1.0.9", "1.1"))
        XCTAssertTrue(required("0.9.0", "1.0.0"))
        XCTAssertTrue(required("1.9.9", "2.0.0"))
    }

    func testNewerIsNotBlocked() {
        XCTAssertFalse(required("1.0.6", "1.0.5"))
        XCTAssertFalse(required("2.0", "1.9.9"))
        XCTAssertFalse(required("1.0.5", "1.0.0"))
    }

    func testPartsCompareAsNumbersNotText() {
        XCTAssertFalse(required("1.0.10", "1.0.9"))
        XCTAssertTrue(required("1.0.9", "1.0.10"))
        XCTAssertTrue(AppVersion("1.0.10")! > AppVersion("1.0.9")!)
        XCTAssertTrue(AppVersion("1.10.0")! > AppVersion("1.9.99")!)
    }

    func testMissingPartsAreZero() {
        XCTAssertEqual(AppVersion("1.0"), AppVersion("1.0.0"))
        XCTAssertEqual(AppVersion("1"), AppVersion("1.0.0.0"))
        XCTAssertFalse(required("1.0", "1.0.0"))
        XCTAssertFalse(required("1.0.0", "1"))
        XCTAssertTrue(required("1.0", "1.0.1"))
        XCTAssertFalse(required("1.0.1", "1.0"))
    }

    func testGarbageParsesToNothing() {
        for garbage in ["", " ", "abc", "1.0.x", "1..0", "1.0.", ".1", "1.0.6-beta", "v1.0.6",
                        " 1.0.6", "1.0.6 ", "1,0,6", "-1.0", "+1.0", "١.٠.٦",
                        "99999999999999999999999.0"] {
            XCTAssertNil(AppVersion(garbage), "'\(garbage)' should not parse")
        }
    }

    func testGarbageFailsOpen() {
        // A minimum that is not a version (a typo in the setting) blocks nobody.
        XCTAssertFalse(required("1.0.5", "abc"))
        XCTAssertFalse(required("1.0.5", ""))
        XCTAssertFalse(required("1.0.5", "1.0.6-beta"))
        // Nor does an app version that is not one.
        XCTAssertFalse(required("garbage", "1.0.6"))
        XCTAssertFalse(required("", "9.9.9"))
        // Nor a missing value on either side: a read that failed.
        XCTAssertFalse(required("1.0.5", nil))
        XCTAssertFalse(required(nil, "1.0.6"))
        XCTAssertFalse(required(nil, nil))
    }

    func testTheShippedMinimumBlocksNoStoreVersion() {
        // 20261130000005 ships '1.0.0', and 1.0.0 is the oldest store version.
        for version in ["1.0.0", "1.0.1", "1.0.2", "1.0.3", "1.0.4", "1.0.5"] {
            XCTAssertFalse(required(version, "1.0.0"), version)
        }
    }
}
