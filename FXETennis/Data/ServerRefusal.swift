//
//  ServerRefusal.swift
//  FXETennis
//
//  Why an action on Tara's or a pro's screens failed, in words. The server's
//  refusal is read by its exact code, never by searching the error's text, so
//  "junior_waiver_required" cannot answer for "waiver_required". The
//  connection is blamed only when the request got no answer (RequestFailure).
//

import Foundation
import Supabase

extension String {
    /// Is the refusal `code` in this error's text? The whole word: as plain
    /// text "waiver_required" also answers for "junior_waiver_required"
    /// (`says` in web/helpers.js is the same rule).
    func says(_ code: String) -> Bool {
        range(of: "(?<![a-z0-9_])\(code)(?![a-z0-9_])", options: .regularExpression) != nil
    }
}

enum ServerRefusal {
    static let changedUnderYou = "That just changed. Here's the latest."

    /// The code the server raised ("clinic_full"); nil when it did not answer.
    static func code(_ error: Error) -> String? {
        guard let refusal = error as? PostgrestError, refusal.code != nil else { return nil }
        return refusal.message
    }

    /// `words`: this screen's lines by code. `otherwise`: a refusal none of them covers.
    static func line(for error: Error, _ words: [String: String],
                     otherwise: String = "That didn't go through.") -> String {
        code(error).flatMap { words[$0] } ?? RequestFailure(error).line ?? otherwise
    }

    /// A switch, a price or a note that did not save.
    static func saveLine(for error: Error) -> String {
        line(for: error, tara, otherwise: "That didn't save.")
    }

    /// Tara's screens: every refusal her own actions can meet.
    static let tara: [String: String] = {
        var words = [
            "already_paid": "Already marked paid.",
            "charged_refund_first": "Already charged: refund it first.",
            "clinic_before_payments": "That clinic ended before card payments were on.",
            "clinic_canceled": "That clinic is canceled.",
            "clinic_full": "That clinic is full now.",
            "clinic_not_over": "The clinic hasn't ended yet.",
            "guest_already_added": "That guest is already on this clinic.",
            "invalid_price": "Enter a price above $0.",
            "name_required": "Enter a first and last name.",
            "name_too_long": "That name is too long.",
            "no_card_on_file": "No card on file for that player.",
            "not_late_yet": "Not late yet.",
            // A pro saving rounds on a clinic that has left their week.
            "not_this_week": "That clinic isn't in your week anymore.",
            "payment_not_held": "That charge is no longer held.",
            "payments_disabled": "Payments are switched off.",
            // The laptop's line (web/junior-sessions.js).
            "session_over": "That session is over.",
        ]
        // Someone got there first (hard rule 3): the screen reloads and says so.
        for code in ["already_canceled", "already_charged", "already_in_round", "approval_already_decided", "approval_not_found",
                     "decline_not_open", "dropin_not_open", "guest_not_found", "invitation_already_answered",
                     "not_in_clinic", "not_in_pool", "not_owed", "not_waivable", "nothing_owed",
                     "registration_not_in", "request_not_pending", "signup_not_open"] {
            words[code] = changedUnderYou
        }
        return words
    }()

    /// These never left the phone, so nothing happened on the server.
    private static let neverSent: Set<URLError.Code> = [
        .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
        .dataNotAllowed, .internationalRoamingOff, .callIsActive,
    ]

    /// False when the change certainly was not made: the server refused it, or
    /// it never left the phone. A lost answer may have gone through.
    static func mayHaveLanded(_ error: Error) -> Bool { code(error) == nil && !neverLeft(error) }

    /// One change from a sheet: nil when it went through, else why not. The
    /// page behind reloads when it changed or may have, so a change whose
    /// answer was lost is on screen beside the line.
    static func change(reload: () async -> Void, line: (Error) -> String, _ work: () async throws -> Void) async -> String? {
        do { try await work() } catch {
            if mayHaveLanded(error) { await reload() }
            return line(error)
        }
        await reload()
        return nil
    }

    private static func neverLeft(_ error: Error) -> Bool {
        (error as? URLError).map { neverSent.contains($0.code) } ?? false
    }

    /// The message sheets. When the answer was lost on the way back nobody can
    /// say whether the message went, so the line does not invite a second one.
    static func messageLine(for error: Error) -> String {
        if !neverLeft(error) && RequestFailure(error) == .unreachable {
            return "The message may have been sent, but the server didn't answer."
        }
        return line(for: error, [
            "message_too_long": "Keep the message under 2,000 characters.",
            "player_not_found": "That player's account was deleted.",
            "player_not_on_clinic": changedUnderYou,
        ], otherwise: "The message didn't send.")
    }
}
