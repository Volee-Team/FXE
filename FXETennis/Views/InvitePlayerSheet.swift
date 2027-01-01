//
//  InvitePlayerSheet.swift
//  FXETennis
//
//  Tara invites anyone, not only the Waitlist (admin_invite_player,
//  20261107000002). Her words, 2026-11-06: "Allow me to invite anyone to a
//  clinic that is not on a waitlist". It is always an invitation: the player
//  gets "A spot opened in ... Accept or decline." and lands in Response
//  Needed; a decline ends it rather than putting them on the Waitlist.
//
//  Item 5 the same day: when the clinic is full, ask first ("are you sure you
//  want to invite ___ your clinic is full"). A question, never a refusal.
//
//  The same search with `placing` is Add a Player: straight into You're In!
//  (place_player), as her laptop's Add player does.
//

import SwiftUI

struct InvitePlayerSheet: View {
    let clinic: ClinicAdmin
    /// The clinic's day and time, as her page says it.
    let when: String
    let inCount: Int
    /// Players already In, waiting or invited on this clinic.
    let onClinic: Set<UUID>
    /// Put them in, rather than ask them.
    var placing = false
    let onInvited: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var found = NameSearch<PlayerSearchResult>()
    @State private var busy = false
    @State private var error: String?
    @State private var confirmFull: PlayerSearchResult?
    private var verb: String { placing ? "Put in clinic" : "Invite" }

    var body: some View {
        NavigationStack {
            ZStack {
                Brand.surfaceGradient.ignoresSafeArea()

                // All of it scrolls: at the largest text the clinic's name and
                // the keyboard leave no room for a list of its own.
                ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.md) {
                    VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
                        Text(clinic.name)
                            .brandFont(.headline)
                            .foregroundStyle(Brand.navy)
                        Text(when)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("admin.invite.clinic")

                    if !placing {
                        Text("They get an invitation to accept or decline.")
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.textSecondary)
                    }

                    TextField("Search by name", text: $query)
                        .brandFont(.body)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .padding(Brand.Spacing.sm)
                        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.sm).stroke(Brand.border, lineWidth: Brand.Layout.borderWidth))
                        .accessibilityIdentifier("admin.invite.search")
                        .onChange(of: query) { _, name in
                            error = nil
                            found.search(name) { try await AdminRepository.searchPlayers($0) }
                        }

                    if let error = error ?? found.error {
                        Text(error)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                            .accessibilityIdentifier("admin.invite.error")
                    }

                    if found.foundNobody {
                        Text("Nobody by that name yet. They may need to sign up in the app first.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.textSecondary)
                            .accessibilityIdentifier("admin.invite.nobody")
                    }

                    VStack(spacing: 0) {
                        ForEach(found.results) { p in
                            row(p)
                            if p.id != found.results.last?.id { Divider().background(Brand.hairline) }
                        }
                    }
                }
                .padding(Brand.Spacing.pageMargin)
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .crispTopEdge()
            .navyTitle(placing ? "Add a Player" : "Invite a Player")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
            .alert(
                confirmFull.map { ClinicFull.question(placing ? .add : .invite, name: $0.displayName,
                                                      inCount: inCount, capacity: clinic.internalCapacity ?? 0) } ?? "",
                isPresented: Binding(get: { confirmFull != nil }, set: { if !$0 { confirmFull = nil } })
            ) {
                Button(verb) {
                    if let p = confirmFull { send(p) }
                    confirmFull = nil
                }
                Button("Cancel", role: .cancel) { confirmFull = nil }
            }
        }
    }

    private func row(_ p: PlayerSearchResult) -> some View {
        let already = onClinic.contains(p.id)
        let name = p.displayName
        return HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(already ? Brand.textSecondary : Brand.textPrimary)
                Text(already ? "Already on this clinic" : [p.juniorLine, p.isMember ? "Member" : "Non-member"].compactMap { $0 }.joined(separator: ", "))
                    .brandFont(.caption)
                    .foregroundStyle(Brand.textSecondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if !already {
                // The pill alone: a tap on a name, to read it, does nothing.
                Button {
                    if ClinicFull.isFull(inCount: inCount, capacity: clinic.internalCapacity) { confirmFull = p } else { send(p) }
                } label: {
                    Text(verb)
                        .brandFont(.chip)
                        .foregroundStyle(Brand.textOnNavy)
                        .padding(.horizontal, Brand.Spacing.sm)
                        .padding(.vertical, Brand.Spacing.xs)
                        .frame(minHeight: Brand.Layout.minTapTarget)
                        // A pill on one line; two lines still fit inside it.
                        .background(RoundedRectangle(cornerRadius: Brand.Layout.minTapTarget / 2).fill(Brand.navy))
                }
                .buttonStyle(.plain)
                .disabled(busy)
                .accessibilityIdentifier("admin.invite.player")
                .accessibilityLabel(placing ? "Put in clinic, \(name)" : "Invite \(name)")
            }
        }
        .frame(minHeight: Brand.Layout.comfortableTapTarget)
        .padding(.vertical, Brand.Spacing.xs)
    }

    private func send(_ p: PlayerSearchResult) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            error = await ServerRefusal.change(reload: onInvited, line: { ClinicFull.inviteError($0, name: p.displayName) }) {
                if placing {
                    try await AdminRepository.place(clinic: clinic.id, player: p.id)
                } else {
                    try await AdminRepository.invitePlayer(clinic: clinic.id, player: p.id)
                }
            }
            if error == nil { dismiss() }
            busy = false
        }
    }
}
