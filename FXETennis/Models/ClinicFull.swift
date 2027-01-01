//
//  ClinicFull.swift
//  FXETennis
//
//  Tara, 2026-11-06 ("Next update", item 5): "Alert admin (me) when clinic is
//  full before I start inviting someone. For example: clinic is 25/25. I
//  invite someone, a message comes up that says 'are you sure you want to
//  invite ___ your clinic is full.'"
//
//  A question, never a refusal: capacity never blocks her (place_player; her
//  for-tara.md answer to question 4, and "Warn me!", 2026-11-09). The count
//  is You're In! plus her guests, as the server counts (clinic_taken).
//

import Foundation
import Supabase

enum ClinicFull {
    /// True when You're In! has reached the clinic's capacity. No capacity set
    /// means no limit, so never full.
    static func isFull(inCount: Int, capacity: Int?) -> Bool {
        guard let capacity else { return false }
        return inCount >= capacity
    }

    /// What she is about to do, in the words on the button she tapped. `add`
    /// is Add guest (decision 0054, item 11: "Warn me!"), Put them in
    /// (decision 0072) and Put in clinic, the laptop's "add Jane Doe".
    enum Action: Sendable { case invite, moveIn, add }

    /// "Are you sure you want to invite Jane Doe? Your clinic is full (25/25)."
    static func question(_ action: Action, name: String, inCount: Int, capacity: Int) -> String {
        let what: String
        switch action {
        case .invite: what = "invite \(name)"
        case .moveIn: what = "move \(name) in"
        case .add: what = "add \(name)"
        }
        return "Are you sure you want to \(what)? Your clinic is full (\(inCount)/\(capacity))."
    }

    /// The same question when it is the server that found the clinic full,
    /// with its count ("8/8", the refusal's hint). Nil for any other answer,
    /// and from a server that sends no count: it could not be told yes either.
    static func question(_ action: Action, name: String, refusal error: Error) -> String? {
        guard ServerRefusal.code(error) == "clinic_full" else { return nil }
        let count = ((error as? PostgrestError)?.hint ?? "").split(separator: "/").compactMap { Int($0) }
        guard count.count == 2 else { return nil }
        return question(action, name: name, inCount: count[0], capacity: count[1])
    }

    /// The server's refusals to an invite of someone not on the Waitlist
    /// (admin_invite_player), in words.
    static func inviteError(_ error: Error, name: String) -> String {
        ServerRefusal.line(for: error, [
            "already_registered": "\(name) is already on this clinic.",
            "clinic_not_published": "Publish the clinic first.",
            "clinic_ended": "That clinic is over.",
            "clinic_canceled": "That clinic is canceled.",
            "player_not_found": "That player's account was deleted.",
            "waiver_required": "\(name) hasn't signed the waiver yet.",
        ])
    }
}
