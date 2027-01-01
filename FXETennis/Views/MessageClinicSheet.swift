//
//  MessageClinicSheet.swift
//  FXETennis
//
//  Message Players on a clinic: a group on it, or one player (decisions 0005
//  and 0051).
//

import PhotosUI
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
    @Environment(\.dynamicTypeSize) private var typeSize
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
    /// Her pictures. They stay here while one player is chosen, who cannot be
    /// sent any (admin_message_player), and are back when a group is.
    @State private var draft = PhotoDraft()
    @State private var picking = false
    @State private var picked: [PhotosPickerItem] = []
    @FocusState private var writing: Bool
    private var unsaved: Bool { hasText || !draft.isEmpty }
    private var hasText: Bool { !body_.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    @State private var sending = false
    @State private var error: String?
    /// The message has left, so Cancel can no longer stop it. Until then, while
    /// photos upload, it can.
    private var gone: Bool { sending && (audience == nil || draft.left) }
    /// Cancel stops the send at once, and then asks about what is on the sheet.
    private var cancelAsks: Binding<Bool> {
        Binding(get: { confirmDiscard }, set: { if $0 { draft.stop() }; confirmDiscard = $0 })
    }
    /// Her saved messages (decision 0030): the Saved menu and Save this message.
    @State private var saved = SavedMessagesModel()

    var body: some View {
        NavigationStack {
            ZStack {
                Brand.surfaceGradient.ignoresSafeArea()

                ScrollView {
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
                        .focused($writing)
                        .accessibilityIdentifier("admin.messageBody")
                        .accessibilityLabel("Message")

                    if draft.needsWords(body_) {
                        Text("Write a message first.")
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.textSecondary)
                            .accessibilityIdentifier("admin.message.needsWords")
                    }

                    SaveMessageButton(model: saved, text: body_)

                    if audience != nil {
                        photos
                    } else if !draft.isEmpty {
                        Text("Photos can't go to one player.")
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.textSecondary)
                            .accessibilityIdentifier("admin.photos.none")
                    }

                    if let error = error ?? (audience == nil ? nil : draft.error) ?? saved.error {
                        Text(error)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                            .accessibilityIdentifier("admin.message.error")
                    }
                }
                .padding(Brand.Spacing.pageMargin)
                // What she said yes to is what goes: nothing changes under it
                // while the photos upload.
                .disabled(sending)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .crispTopEdge()
            .navyTitle("Message Players")
            .navigationBarTitleDisplayMode(.inline)
            .task { await saved.load() }
            // A swipe cannot close it while it is sending either. Should
            // anything else, a message still uploading does not go.
            .onDisappear { draft.stop() }
            .keepsUnsaved(unsaved || sending, asking: $confirmDiscard, question: "Discard this message?") { dismiss() }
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
                Text(PhotoDraft.recap(to: recipients, body_.trimmingCharacters(in: .whitespacesAndNewlines),
                                      photos: audience == nil ? 0 : draft.photos.count))
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton(unsaved: unsaved, sending: gone, asking: cancelAsks) { dismiss() }
                }
                .onNavy()
                ToolbarItem(placement: .confirmationAction) {
                    if sending {
                        // Words, not a button that is off: that one all but
                        // vanishes on navy, and photos take seconds.
                        Text("Sending…")
                            .foregroundStyle(Brand.textOnNavy)
                            .fixedSize()
                            .accessibilityIdentifier("admin.sending")
                    } else {
                        Button { confirmSend = true } label: { NavyBarLabel("Send") }
                            .disabled(!hasText || draft.preparing > 0
                                      || (to == .onePlayer && player == nil))
                            .accessibilityIdentifier("admin.sendMessage")
                            .tint(Brand.textOnNavy)
                    }
                }
                .onNavy()
            }
        }
    }

    /// Apple's photo picker runs outside the app and hands over only what she picks,
    /// so iOS asks for no permission.
    private var photos: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Button {
                writing = false   // or the keyboard comes back over what she picked
                picking = true
            } label: {
                Label("Add photos", systemImage: "photo.on.rectangle")
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.navy)
                    .frame(minHeight: Brand.Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("admin.addPhotos")
            .photosPicker(isPresented: $picking, selection: $picked, matching: .images)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task { await draft.add(items.map { item in { try await item.loadTransferable(type: Data.self) } }) }
            }

            if !draft.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 200 : 96), spacing: Brand.Spacing.xs, alignment: .top)],
                          alignment: .leading, spacing: Brand.Spacing.xs) {
                    ForEach(draft.photos) { photo in
                        VStack(spacing: 0) {
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .overlay { Image(uiImage: photo.thumbnail).resizable().scaledToFill() }
                                .clipShape(RoundedRectangle(cornerRadius: Brand.Radius.sm))
                                .accessibilityElement()
                                .accessibilityLabel("Photo from \(Club.coach)")
                                .accessibilityAddTraits(.isImage)
                            Button("Remove") { draft.remove(photo.id) }
                                .brandFont(.subheadline)
                                .foregroundStyle(Brand.Status.canceled.ink)
                                .frame(maxWidth: .infinity, minHeight: Brand.Layout.minTapTarget)
                                .contentShape(Rectangle())
                                .accessibilityIdentifier("admin.photo.remove")
                        }
                    }
                    if draft.preparing > 0 {
                        ProgressView()
                            .tint(Brand.navy)
                            .frame(maxWidth: .infinity, minHeight: 96)
                    }
                }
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
        error = nil
        draft.begin()
        // She sends and puts the phone away. A message that runs out of time
        // stays here: days later, with the app open again, is not when she
        // meant it to go.
        let hold = BackgroundHold("clinic-message")
        hold.onExpiry = { draft.stop() }
        let text = body_.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if let audience {
                let id = clinic.id
                error = await draft.send("\(audience.rawValue)\n\(text)",
                    upload: { try await ClinicPhotoRepository.upload($0, clinic: id) },
                    deliver: { try await AdminRepository.sendMessage(clinic: id, audience: audience, body: text, photos: $0) })
            } else if let player {
                do { try await AdminRepository.messagePlayer(player, body: text, clinic: clinic.id) }
                catch { self.error = ServerRefusal.messageLine(for: error) }
            }
            if error == nil { dismiss() }
            sending = false
            hold.end()
        }
    }
}
