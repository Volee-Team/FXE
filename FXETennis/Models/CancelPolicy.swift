//
//  CancelPolicy.swift
//  FXETennis
//
//  Canceling later than app_settings.cancel_cutoff_hours before the start
//  (3, decision 0013) costs the full fee, with an optional note for Tara. The
//  rule is the server's (cancel_registration). This is only the app's copy of
//  the question "are we inside it?", so the screen can say so before the tap.
//

import Foundation

enum CancelPolicy {
    /// True when the clinic starts in less than `cutoffHours` from `now`,
    /// including a clinic that already started.
    static func isInsideCutoff(startsAt: Date, cutoffHours: Int, now: Date = Date()) -> Bool {
        startsAt.timeIntervalSince(now) < TimeInterval(cutoffHours) * 3600
    }
}
