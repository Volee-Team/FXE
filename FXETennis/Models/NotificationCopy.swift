//
//  NotificationCopy.swift
//  FXETennis
//
//  The words of the one notification this phone writes itself, the "Remind
//  me" reminder (RegistrationReminder), and how a day and a time read in a
//  sentence. Every other notification's words come from the server;
//  docs/notifications.md is the catalogue.
//

import Foundation

enum FXENotification {
    /// Tara's, verbatim (2026-08-02), punctuation included.
    static let registrationIsOpen = "Registration is LIVE!! Hope to see you on the court"

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        // POSIX, so the format is read literally, not re-ordered by the
        // phone's regional settings.
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = ClubTime.zone
        f.dateFormat = format
        return f
    }

    /// "Thursday"
    static func day(_ date: Date) -> String { formatter("EEEE").string(from: date) }

    /// "9:00 AM"
    static func time(_ date: Date) -> String { formatter("h:mm a").string(from: date) }

    /// "Aug 6"
    static func date(_ date: Date) -> String { formatter("MMM d").string(from: date) }
}
