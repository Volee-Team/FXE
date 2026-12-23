//
//  MessageClinicSheet.swift
//  FXETennis
//
//  Message Players on a clinic: a group on it, or one player (decisions 0005
//  and 0051).
//

import SwiftUI

/// Compose a clinic message to one audience. Push only, no duplicate email, and
/// it stays on the clinic page for that audience (decision 0005).
struct MessageClinicSheet: View {
    let clinic: ClinicAdmin
    let unpaidCount: Int
    let zelleAllowed: Bool
    /// Everyone on this clinic who is not canceled, for "One player".
    let roster: [RosterEntry]
    /// A player to start on (a tapped roster name); nil starts on Everyone.
    var startWith: UUID? = nil

    /// A group, or one player (20261107000002). Tara, pointing at this
    /// sheet's To menu, 2026-11-06: "For instance, here - option to message
    /// individual".
    enum To: Hashable {
        case group(MessageAudience)
        case onePlayer
    }

    @Environment(\.dismiss) private var dismiss
    @State private var to: To = .group(.everyone)
    @State private var player: UUID?
    /// Send asks first, showing who gets it and the message (Tara,
    /// 2026-11-23: "are you sure you want to send this message with a recap
    /// of the message to players").
    @State private var confirmSend = false
    private var audience: MessageAudience? {
        if case .group(let a) = to { return a }
        return nil
    }
    @State private var body_ = ""
    @State private var confirmDiscard = false
    private var hasText: Bool { !body_.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    @State private var sending = false
    @State private var error: String?
    /// Her saved messages (decision 0030): the Saved menu and Save this message.
    @State private var saved = SavedMessagesModel()

    var body: some View {
        NavigationStack {
            ZStack {
                Brand.surfaceGradient.ignoresSafeArea()

                VStack(alignment: .leading, spacing: Brand.Spacing.md) {
                    Text("To")
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.textSecondary)

                    Picker("To", selection: $to) {
                        ForEach(MessageAudience.offered(zelleAllowed: zelleAllowed)) { a in
                            Text(a.label).tag(To.group(a))
                        }
                        if !roster.isEmpty {
                            Text("One player").tag(To.onePlayer)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(Brand.navy)
                    .accessibilityIdentifier("admin.messageAudience")

                    if to == .onePlayer {
                        Picker("Player", selection: $player) {
                            Text("Choose a player").tag(UUID?.none)
                            ForEach(roster) { entry in
                                Text(entry.displayName).tag(UUID?.some(entry.registration.playerId))
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(Brand.navy)
                        .accessibilityIdentifier("admin.messagePlayer")
                    }

                    if audience == .unpaid {
                        Text("\(unpaidCount) unpaid.")
                            .brandFont(.caption)
                            .foregroundStyle(Brand.textSecondary)
                    }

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
            .navyTitle("Message Players")
            .navigationBarTitleDisplayMode(.inline)
            .task { await saved.load() }
            .keepsUnsaved(hasText, asking: $confirmDiscard, question: "Discard this message?") { dismiss() }
            .onAppear {
                if let startWith, roster.contains(where: { $0.registration.playerId == startWith }) {
                    to = .onePlayer
                    player = startWith
                }
            }
            .alert("Send this message?", isPresented: $confirmSend) {
                Button("Send") { send() }
                    .accessibilityIdentifier("admin.sendMessage.confirm")
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("To \(recipients):\n\n\(body_.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasText { confirmDiscard = true } else { dismiss() } }
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : "Send") { confirmSend = true }
                        .disabled(sending || !hasText
                                  || (to == .onePlayer && player == nil))
                        .accessibilityIdentifier("admin.sendMessage")
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
        }
    }

    /// Who the confirmation names: the group as the To menu says it, or the
    /// player chosen.
    private var recipients: String {
        if let audience { return audience.label }
        return roster.first(where: { $0.registration.playerId == player })?.displayName ?? "One player"
    }

    private func send() {
        sending = true
        let text = body_.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                if let audience {
                    try await AdminRepository.sendMessage(clinic: clinic.id, audience: audience, body: text)
                } else if let player {
                    try await AdminRepository.messagePlayer(player, body: text, clinic: clinic.id)
                }
                dismiss()
            } catch {
                self.error = ServerRefusal.messageLine(for: error)
            }
            sending = false
        }
    }
}
