//
//  Waiting.swift
//  FXETennisUITests
//
//  How the UI tests wait. Nothing here changes what a test checks.
//  JuniorsFlowUITests and AccessibilityAuditUITests still use Apple's wait.
//

import XCTest

extension XCUIElement {
    /// waitForExistence, without its first second. Apple's looks about once a
    /// second and starts after one, so 495 waits for something already on
    /// screen took 578 s of one 45-minute run (2026-12-27). This looks at
    /// once, then five times a second, for the same time in all, and answers
    /// the same: true when it is there, false when the time runs out.
    func appears(within timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while true {
            if exists { return true }
            if Date() >= end { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    /// Waits until it is there AND says one of `labels`. For a button that
    /// stays on screen while its words change (Register, then Cancel
    /// Registration once the server has answered): appears(within:) is already
    /// true for the old words, and Apple's wait only hid that by looking a
    /// second late (iOS 27 run 52193588968, 2026-12-28).
    func says(_ labels: String..., within timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while true {
            if exists && labels.contains(label) { return true }
            if Date() >= end { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }
}

// Checking that something is NOT there: `XCTAssertFalse(x.exists)` is only true
// once the screen has finished loading. Straight after a sign-in or a new page,
// write `XCTAssertFalse(x.appears(within: 3))`: it watches for that long and
// fails the moment x shows (review, 2026-12-30).

enum SavePasswordSheet {
    /// scripts/ci-ui-tests.sh turns password saving off on its simulator and
    /// says so here, only after reading the setting back. iOS then never shows
    /// "Save Password?", so one look is enough. Anywhere else (a Mac, Xcode)
    /// the sheet can still come late and cover the app: wait for it as before.
    static let isTurnedOff = ProcessInfo.processInfo.environment["FXE_PASSWORD_SAVING_OFF"] == "1"

    static func wait(_ seconds: TimeInterval) -> TimeInterval { isTurnedOff ? 0 : seconds }

    /// Lets the sheet finish opening, taps Not Now, and waits for it to go.
    /// Tapped within 0.3 s of showing, iOS 27.2 hides the sheet but leaves its
    /// window over the app, and every touch after that is lost: the sign-up
    /// test typed its first name into nothing (2026-12-31, 4 of 4 tries on a
    /// Mac; after one second, 0 of 2). `appears` is quick enough to do that;
    /// Apple's slower wait never was.
    static func close(_ notNow: XCUIElement) {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        notNow.tap()
        XCTAssertTrue(notNow.waitForNonExistence(timeout: 5), "Save Password? stayed over the app after Not Now")
    }
}

enum SignIn {
    /// Taps Sign In (or Create Account). Supabase's default is 30 of those in
    /// five minutes from one address, then one more every ten seconds, and the
    /// quicker suite reaches it: 12 player tests in a row were refused (iOS 26
    /// run 52959277582, 2026-12-31). When the app says exactly that, wait and
    /// tap again, as it asks. Any other error is left for the test to report.
    static func submit(_ app: XCUIApplication) {
        app.buttons["auth.submit"].tap()
        waitOutTheLimit(app)
    }

    /// Ends the moment the sign-in screen is gone, or after eight seconds
    /// without those words.
    static func waitOutTheLimit(_ app: XCUIApplication) {
        let form = app.textFields["auth.email"]
        let limited = app.staticTexts.matching(NSPredicate(format: "label == %@", "Too many attempts. Try again in a minute.")).firstMatch
        for _ in 0..<6 {
            let end = Date().addingTimeInterval(8)
            while !limited.exists && form.exists && Date() < end {
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
            guard limited.exists else { return }
            RunLoop.current.run(until: Date().addingTimeInterval(20))
            guard form.exists else { return }
            app.buttons["auth.submit"].tap()
            _ = limited.waitForNonExistence(timeout: 2)   // the old words, not a new refusal
        }
    }
}
