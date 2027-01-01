//
//  SignUpClose.swift
//  FXETennis
//
//  When sign-up closes for one clinic: three hours before the start unless
//  Tara says otherwise (decision 0007 §5). Her laptop can change it since pull
//  request 268; this is the phone's half. Moments are compared as moments, so a clock
//  change between two of them alters nothing; the words are Charlotte time.
//

import Foundation

enum SignUpClose {
    /// Not once the clinic has started or is canceled: nothing is left to close.
    static func canChange(_ clinic: ClinicAdmin, now: Date = .now) -> Bool {
        !clinic.isCanceled && clinic.startsAt > now
    }

    /// The close as the sheet found it, and what she picked. The clinic can
    /// reload behind the sheet; that is not her changing anything.
    struct Edit: Equatable {
        let was: Date
        var closes: Date
        init(_ clinic: ClinicAdmin) {
            was = clinic.closesAt ?? clinic.startsAt
            closes = was
        }
        var changed: Bool { closes != was }

        /// What the calendar offers: nothing after the start, and always the
        /// time it opened on.
        func offered(starts: Date) -> PartialRangeThrough<Date> { ...max(starts, was) }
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
