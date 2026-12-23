//
//  MessagePlayerSheet.swift
//  FXETennis
//
//  Tara writes to one player (admin_message_player, 20261107000002). Her
//  words, 2026-11-06: "Allow me to send a message to anyone whenever they are
//  (meaning in a clinic, not registered, on a waitlist, etc)", and on her
//  screenshot of Message Players: "option to message individual".
//
//  From the Players tab there is no clinic: the message is a notification.
//  The clinic's own Message sheet sends to one player through its To menu
//  (MessageClinicSheet), and that one is kept on the clinic page for them.
//  Same box, same Saved menu, as her group messages (decision 0030).
//
//  MessageEveryoneSheet, below, is the Players tab's other message: to
//  everyone on the app, or members or non-members only
//  (admin_message_everyone, 20261130000006; John, 2026-11-30).
//

import SwiftUI

struct MessagePlayerSheet: View {
    let playerId: UUID
    let name: String

    @Environment(\.dismiss) private var dismiss
    @State private var body_ = ""
    @State private var confirmDiscard = false
    private var hasText: Bool { !body_.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    @State private var sending = false
    /// Send asks first, with the message read back (Tara, 2026-11-23), as
    /// on the clinic's Message Players.
    @State private var confirmSend = false
    @State private var error: String?
    @State private var saved = SavedMessagesModel()

    var body: some View {
        NavigationStack {
            ZStack {
                Brand.surfaceGradient.ignoresSafeArea()

                VStack(alignment: .leading, spacing: Brand.Spacing.md) {
                    Text("To \(name)")
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.textSecondary)
                        .accessibilityIdentifier("admin.messagePlayer.to")

                    SavedMessagesMenu(model: saved, text: $body_)

                    TextEditor(text: $body_)
                        .brandFont(.body)
                        .frame(minHeight: 140)
                        .padding(Brand.Spacing.xs)
                        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.sm).stroke(Brand.border, lineWidth: Brand.Layout.borderWidth))
                        .accessibilityIdentifier("admin.messageBody")
                        .accessibilityLabel("Message")

                    SaveMessageButton(model: saved, text: body_)

                    if let error = error ?? saved.error {
                        Text(error)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                    }

                    Spacer()
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .crispTopEdge()
            .navyTitle("Message Player")
            .navigationBarTitleDisplayMode(.inline)
            .task { await saved.load() }
            .keepsUnsaved(hasText, asking: $confirmDiscard, question: "Discard this message?") { dismiss() }
            .alert("Send this message?", isPresented: $confirmSend) {
                Button("Send") { send() }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("To \(name):\n\n\(body_.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasText { confirmDiscard = true } else { dismiss() } }
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : "Send") { confirmSend = true }
                        .disabled(sending || !hasText)
                        .accessibilityIdentifier("admin.sendMessage")
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
        }
    }

    private func send() {
        sending = true
        Task {
            do {
                try await AdminRepository.messagePlayer(
                    playerId, body: body_.trimmingCharacters(in: .whitespacesAndNewlines), clinic: nil)
                dismiss()
            } catch {
                self.error = ServerRefusal.messageLine(for: error)
            }
            sending = false
        }
    }
}

// MARK: - Message everyone

/// Who Message everyone reaches (admin_message_everyone, 20261130000006).
/// The server decides who is in each: a member is an account with an active
/// member player; a non-member one with active players and no member;
/// Everyone also takes accounts with no player, such as a pro.
enum EveryoneAudience: String, CaseIterable, Identifiable, Sendable {
    case everyone, members, nonmembers

    var id: String { rawValue }

    /// The To menu.
    var label: String {
        switch self {
        case .everyone: return "Everyone"
        case .members: return "Members"
        case .nonmembers: return "Non-members"
        }
    }

    /// The confirmation's first line: "To everyone (12 people):", or with no
    /// number when the count could not be read.
    func recap(count: Int?) -> String {
        let who: String
        switch self {
        case .everyone: who = "everyone"
        case .members: who = "members"
        case .nonmembers: who = "non-members"
        }
        guard let count else { return "To \(who):" }
        return "To \(who) (\(count) \(count == 1 ? "person" : "people")):"
    }
}

/// Tara writes to everyone on the app at once, or to members or non-members
/// only (John, 2026-11-30). From the Players tab, so a notification only,
/// like a one-player message from there. Same box, Saved menu and
/// read-back before sending as MessagePlayerSheet.
struct MessageEveryoneSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var audience: EveryoneAudience = .everyone
    /// How many the send would reach, from admin_everyone_count; nil while
    /// loading or when it failed, and the confirmation then names no number.
    @State private var count: Int?
    @State private var body_ = ""
    @State private var confirmDiscard = false
    private var hasText: Bool { !body_.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    @State private var sending = false
    @State private var confirmSend = false
    @State private var error: String?
    @State private var saved = SavedMessagesModel()

    var body: some View {
        NavigationStack {
            ZStack {
                Brand.surfaceGradient.ignoresSafeArea()

                VStack(alignment: .leading, spacing: Brand.Spacing.md) {
                    Text("To")
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.textSecondary)

                    Picker("To", selection: $audience) {
                        ForEach(EveryoneAudience.allCases) { a in
                            Text(a.label).tag(a)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(Brand.navy)
                    .accessibilityIdentifier("admin.everyone.audience")

                    SavedMessagesMenu(model: saved, text: $body_)

                    TextEditor(text: $body_)
                        .brandFont(.body)
                        .frame(minHeight: 140)
                        .padding(Brand.Spacing.xs)
                        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.sm).stroke(Brand.border, lineWidth: Brand.Layout.borderWidth))
                        .accessibilityIdentifier("admin.messageBody")
                        .accessibilityLabel("Message")

                    SaveMessageButton(model: saved, text: body_)

                    if let error = error ?? saved.error {
                        Text(error)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                    }

                    Spacer()
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .crispTopEdge()
            .navyTitle("Message everyone")
            .navigationBarTitleDisplayMode(.inline)
            .task { await saved.load() }
            .keepsUnsaved(hasText, asking: $confirmDiscard, question: "Discard this message?") { dismiss() }
            // The number follows the To menu.
            .task(id: audience) {
                count = nil
                count = try? await AdminRepository.everyoneCount(audience)
            }
            .alert("Send this message?", isPresented: $confirmSend) {
                Button("Send") { send() }
                    .accessibilityIdentifier("admin.sendMessage.confirm")
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("\(audience.recap(count: count))\n\n\(body_.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasText { confirmDiscard = true } else { dismiss() } }
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : "Send") { confirmSend = true }
                        .disabled(sending || !hasText)
                        .accessibilityIdentifier("admin.sendMessage")
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
        }
    }

    private func send() {
        sending = true
        Task {
            do {
                _ = try await AdminRepository.messageEveryone(
                    audience, body: body_.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
            } catch {
                self.error = ServerRefusal.messageLine(for: error)
            }
            sending = false
        }
    }
}
