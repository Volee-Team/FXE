//
//  PrivateNoteDraft.swift
//  FXETennis
//
//  Tara's private note on a player, as her Player page edits it. The server
//  deletes a note saved empty, so a note that failed to load must never look
//  like an empty one she can save over (audit 2026-12-21, S3).
//

import Foundation

struct PrivateNoteDraft: Equatable, Sendable {
    /// What the server holds; nil until it has been read.
    private(set) var saved: String?
    var text = ""

    var isLoaded: Bool { saved != nil }

    /// Only a note that was read, and then changed.
    var canSave: Bool { saved.map { $0 != text } ?? false }

    /// A read fills the box once; one that lands later never replaces typing.
    mutating func loaded(_ body: String) {
        guard saved == nil else { return }
        saved = body
        text = body
    }

    /// `body` is what was sent, so words typed during the save stay unsaved.
    mutating func didSave(_ body: String) { saved = body }
}
