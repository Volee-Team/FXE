//
//  SavedMessagesControls.swift
//  FXETennis
//
//  The Saved menu and "Save this message" in Message Players (decision 0030).
//  Choosing a saved message only fills the box; Tara still picks the audience
//  and taps Send, exactly as before.
//

import SwiftUI

@MainActor
@Observable
final class SavedMessagesModel {
    var messages: [SavedMessage] = []
    /// Read at least once: until then an empty menu does not say there are none.
    private(set) var loaded = false
    var busy = false
    var error: String?

    func load() async {
        do {
            messages = try await SavedMessagesRepository.list()
            loaded = true
            error = nil
        } catch {
            self.error = "Couldn't load your saved messages."
        }
    }

    func save(_ text: String) async {
        guard let body = SavedMessageRule.savable(text) else { return }
        await run { try await SavedMessagesRepository.save(body) }
    }

    func remove(_ message: SavedMessage) async {
        await run { try await SavedMessagesRepository.remove(message.id) }
    }

    private func run(_ work: () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do {
            try await work()
            await load()
        } catch {
            self.error = ServerRefusal.saveLine(for: error)
        }
    }
}

/// The saved messages as a menu above the box. Choosing one fills the box;
/// Remove is a submenu naming each one, so nothing is removed by one stray tap.
struct SavedMessagesMenu: View {
    let model: SavedMessagesModel
    @Binding var text: String
    /// A saved message waiting on "Replace what you typed?".
    @State private var replacing: String?

    /// Words she typed and has not saved are asked about before they go.
    private func choose(_ body: String) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty || model.messages.contains(where: { $0.body == typed }) {
            text = body
        } else {
            replacing = body
        }
    }

    var body: some View {
        Menu {
            if model.messages.isEmpty {
                Text(model.loaded ? "No saved messages yet." : (model.error ?? "Loading…"))
            } else {
                ForEach(model.messages) { message in
                    Button { choose(message.body) } label: { Text(message.body) }
                }
                Divider()
                Menu("Remove") {
                    ForEach(model.messages) { message in
                        Button(role: .destructive) {
                            Task { await model.remove(message) }
                        } label: { Text(message.body) }
                    }
                }
            }
        } label: {
            Label("Saved", systemImage: "text.bubble")
                .brandFont(.button)
                .frame(maxWidth: .infinity)
                .frame(minHeight: Brand.Layout.comfortableTapTarget)
                .foregroundStyle(Brand.navy)
                .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.sm).stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
        }
        .disabled(model.busy)
        .accessibilityIdentifier("admin.savedMessages")
        .alert("Replace what you typed?", isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } })) {
            Button("Replace") { if let replacing { text = replacing } }
            Button("Keep editing", role: .cancel) {}
        }
    }
}

/// Under the box: keeps the current text for next time.
struct SaveMessageButton: View {
    let model: SavedMessagesModel
    let text: String

    var body: some View {
        let savable = SavedMessageRule.savable(text) != nil
        Button {
            Task { await model.save(text) }
        } label: {
            Text("Save this message")
                .brandFont(.subheadline)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .foregroundStyle(savable && !model.busy ? Brand.navy : Brand.textSecondary)
        }
        .buttonStyle(.plain)
        .disabled(!savable || model.busy)
        .accessibilityIdentifier("admin.saveMessage")
    }
}
