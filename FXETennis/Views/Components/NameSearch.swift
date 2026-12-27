//
//  NameSearch.swift
//  FXETennis
//
//  Search by name as Tara or a pro types, shared by the player directory, the
//  invite sheet and Add Walk-In. "Nobody by that name" may be said only for
//  an answer to what is in the box now, never while it is still being asked
//  and never when the search failed.
//

import SwiftUI

@MainActor
@Observable
final class NameSearch<Row: Sendable> {
    enum State: Equatable { case idle, searching, answered, failed(String) }

    private(set) var results: [Row] = []
    private(set) var state: State = .idle
    var foundNobody: Bool { state == .answered && results.isEmpty }
    var error: String? {
        if case .failed(let line) = state { return line }
        return nil
    }

    private var task: Task<Void, Never>?
    /// The name `results` answers.
    private var answered = ""
    private let pause: Duration

    init(pause: Duration = .milliseconds(250)) { self.pause = pause }

    /// The last search wins: a slower answer to an earlier one is dropped.
    func search(_ text: String, _ find: @escaping @Sendable (String) async throws -> [Row]) {
        task?.cancel()
        let name = text.trimmingCharacters(in: .whitespaces)
        guard name.count >= 2 else {
            results = []
            state = .idle
            return
        }
        state = .searching
        task = Task {
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            do {
                let found = try await find(name)
                guard !Task.isCancelled else { return }
                results = found
                answered = name
                state = .answered
            } catch {
                guard !Task.isCancelled else { return }
                // The same name asked again (after a save on a player's page)
                // keeps its rows; another name's rows would be wrong ones.
                if name != answered { results = [] }
                state = .failed(RequestFailure(error).line ?? "Couldn't search right now.")
            }
        }
    }

    /// Waits for the search that is out, for tests.
    func settle() async { await task?.value }
}
