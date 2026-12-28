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

    /// "Yes, cancel my spot": the setting and the clock are read again here,
    /// not taken from when the page opened. Late now means `late` (her
    /// sentence and the note), and a setting that cannot be read stops the
    /// cancel. Until 2026-12-28 it was then taken to be 3, so with a longer
    /// cutoff a late cancel would have been charged with no word of it.
    static func cancel(startsAt: Date, hours: () async throws -> Int,
                       late: (Int) -> Void, cancel: () async throws -> Void) async throws {
        let cutoff = try await hours()
        if isInsideCutoff(startsAt: startsAt, cutoffHours: cutoff) { late(cutoff) } else { try await cancel() }
    }
}
