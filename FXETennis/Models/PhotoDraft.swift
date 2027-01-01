//
//  PhotoDraft.swift
//  FXETennis
//
//  The pictures on a message Tara has not sent yet.
//
//  They go up when she taps Send, not as she picks them: one she removes, or
//  a message she cancels, never leaves her phone. Each remembers where it was
//  stored, so Send after a failure uploads only the ones that are not there
//  yet, and the same photo is never up twice for one message.
//

import SwiftUI

@MainActor
@Observable
final class PhotoDraft {
    struct Photo: Identifiable {
        let id = UUID()
        let jpeg: Data
        let thumbnail: UIImage
        /// Where the server stored it; nil until it is up.
        fileprivate(set) var path: String?
    }

    private(set) var photos: [Photo] = []
    /// Picked and still being read and made smaller.
    private(set) var preparing = 0
    private(set) var error: String?
    var isEmpty: Bool { photos.isEmpty && preparing == 0 }

    /// The first try whose answer was lost: it may have gone out.
    private var unanswered: Try?
    private struct Try: Equatable { let message: String; let paths: [String] }

    /// Uploads take seconds. Until the message itself has left, Cancel, a
    /// closed sheet or iOS taking the time back stops it: that try never goes
    /// out, whatever happens next. Each Send starts with `begin`.
    func begin() { stopped = false }
    func stop() { stopped = true }
    private var stopped = false
    /// The message itself is on its way, and nothing can stop it.
    private(set) var left = false

    /// One at a time, so ten pictures never sit in memory at full size.
    func add(_ picked: [@Sendable () async throws -> Data?]) async {
        error = nil
        preparing += picked.count
        for read in picked {
            if let photo = await Self.small(read) { photos.append(photo) } else { error = "Couldn't add that photo." }
            preparing -= 1
        }
    }

    private nonisolated static func small(_ read: @escaping @Sendable () async throws -> Data?) async -> Photo? {
        await Task.detached(priority: .userInitiated) {
            guard let original = try? await read(),   // quiet: nil is said as "Couldn't add that photo."
                  let jpeg = ClinicPhoto.jpeg(from: original),
                  let small = ClinicPhoto.image(from: jpeg, longSide: 400) else { return nil }
            return Photo(jpeg: jpeg, thumbnail: UIImage(cgImage: small))
        }.value
    }

    func remove(_ id: UUID) { photos.removeAll { $0.id == id } }

    /// Uploads what is not up yet, then sends the message with every path, in
    /// the order picked. Nil when it went, else the line that says why not.
    /// `message` is the words and who they go to, to know a second try of the
    /// same message from a new one.
    func send(_ message: String, upload: (Data) async throws -> String,
              deliver: ([String]) async throws -> Void) async -> String? {
        do {
            for photo in photos where photo.path == nil && !stopped {
                let path = try await upload(photo.jpeg)
                if let i = photos.firstIndex(where: { $0.id == photo.id }) { photos[i].path = path }
            }
        } catch {
            // Not messageLine: no message was sent yet, so none "may have been".
            return ServerRefusal.line(for: error, [:], otherwise: "The message didn't send.")
        }
        guard !stopped else { return "The message didn't send." }
        left = true
        defer { left = false }
        let this = Try(message: message, paths: photos.compactMap(\.path))
        do {
            try await deliver(this.paths)
            return nil
        } catch {
            switch ServerRefusal.code(error) {
            // The photos are on a message already, and only this sheet knows
            // their names: the try whose answer was lost did go out.
            case "photo_in_use" where this == unanswered: return nil
            // On an earlier, different message, or gone: the next Send
            // uploads them again.
            case "photo_in_use", "photo_not_found":
                for i in photos.indices { photos[i].path = nil }
            default: break
            }
            if ServerRefusal.mayHaveLanded(error), unanswered == nil { unanswered = this }
            return ServerRefusal.messageLine(for: error)
        }
    }

    /// Photos alone are not a message: Send is off, and the sheet says why.
    func needsWords(_ text: String) -> Bool {
        !isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What the confirmation asks her to read back.
    static func recap(to who: String, _ text: String, photos: Int) -> String {
        let words = "To \(who):\n\n\(text)"
        guard photos > 0 else { return words }
        return words + "\n\n" + (photos == 1 ? "With 1 photo." : "With \(photos) photos.")
    }
}
