//
//  SignUpClose.swift
//  FXETennis
//
//  When sign-up closes for one clinic: three hours before the start unless
//  Tara says otherwise (decision 0007 §5). Her laptop could always change it;
//  this is the phone's half. Moments are compared as moments, so a clock
//  change between two of them alters nothing; the words are Charlotte time.
//

import Foundation

enum SignUpClose {
    /// Not once the clinic has started or is canceled: nothing is left to close.
    static func canChange(_ clinic: ClinicAdmin, now: Date = .now) -> Bool {
        !clinic.isCanceled && clinic.startsAt > now
    }

    /// Why this moment cannot be the close, or nil. `was`: the close when the
    /// sheet opened; one she did not touch is never called too early.
    /// `opens`: the first opening, the members'.
    static func refusal(_ closes: Date, was: Date?, starts: Date, opens: Date?) -> String? {
        if closes > starts { return "Sign-up can't close after the clinic starts." }
        if let opens, closes != was, closes <= opens { return "Sign-up can't close before it opens." }
        return nil
    }

    /// "Sun, Mar 14, 6:00 AM"
    static func line(_ closes: Date) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()
        style.timeZone = ClubTime.zone
        return closes.formatted(style)
    }
}
