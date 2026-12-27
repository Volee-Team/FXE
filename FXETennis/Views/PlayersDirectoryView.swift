//
//  PlayersDirectoryView.swift
//  FXETennis
//
//  Tara's directory: everything she does to a PERSON rather than a
//  registration. Search (forgiving, "Ann" finds Joann), correct membership,
//  retire or bring back a player, and keep a private note.
//
//  The note is one of the nine hidden facts (CLAUDE.md hard rule 1): it is
//  read and written through admin-only RPCs, and the player-facing app has no
//  path to it at all. `search_players` reports only whether a note exists.
//

import SwiftUI

struct PlayersDirectoryView: View {
    @State private var query = ""
    @State private var includeInactive = false
    @State private var found = NameSearch<PlayerSearchResult>()
    @State private var messagingEveryone = false

    var body: some View {
        ZStack {
            CourtBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.md) {
                    // John, 2026-11-30: Tara messages everyone on the app at
                    // once (admin_message_everyone), or members or
                    // non-members only.
                    Button { messagingEveryone = true } label: {
                        Label("Message everyone", systemImage: "megaphone")
                            .brandFont(.chip)
                            .foregroundStyle(Brand.textOnNavy)
                            .padding(.horizontal, Brand.Spacing.sm)
                            .frame(minHeight: Brand.Layout.minTapTarget)
                            .background(Capsule().fill(Brand.navy))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("admin.players.messageEveryone")
                    .sheet(isPresented: $messagingEveryone) {
                        MessageEveryoneSheet()
                    }

                    // Our own field, not `.searchable`: on iOS 17 the system's
                    // sat in the navy bar as a dark box with a dark grey
                    // prompt, hard to read (iPhone 15, 2026-10-01). White, like
                    // every other field in the app, on every iOS.
                    HStack(spacing: Brand.Spacing.xs) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(Brand.textSecondary)
                            .accessibilityHidden(true)
                        // One line, as a search field is: it scrolls sideways
                        // rather than losing what is typed. (A field allowed
                        // to grow is reported as its 19-point inner text area,
                        // too small to tap: iOS 17, 2026-10-01.)
                        TextField("Search by name", text: $query)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            // The field itself is the tap target, 44 points
                            // at least; padding outside it was not (19 points,
                            // the audit on iOS 17, 2026-10-01).
                            .padding(.vertical, Brand.Spacing.sm)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("admin.players.search")
                    }
                    .brandFont(.body)
                    .padding(.horizontal)
                    .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))

                    Toggle("Show inactive players", isOn: $includeInactive)
                        .brandFont(.subheadline)
                        .tint(Brand.navy)
                        .accessibilityIdentifier("admin.players.inactive")
                        .onChange(of: includeInactive) { _, _ in search() }

                    if let error = found.error {
                        Text(error)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                    }

                    if found.state == .idle {
                        Text("Type at least two letters of a name.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.textSecondary)
                    } else if found.foundNobody {
                        Text("Nobody by that name yet. They may need to sign up in the app first.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.textSecondary)
                    } else if !found.results.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(found.results) { player in
                                NavigationLink {
                                    PlayerAdminDetailView(player: player) { search() }
                                } label: {
                                    row(player)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("admin.players.row")
                                if player.id != found.results.last?.id {
                                    Divider().background(Brand.hairline)
                                }
                            }
                        }
                        .padding(.horizontal, Brand.Spacing.cardPadding)
                        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
                    }
                }
                .padding(Brand.Spacing.pageMargin)
            }
        }
        .crispTopEdge()
        .navyTitle("Players")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: query) { _, _ in search() }
    }

    private func row(_ player: PlayerSearchResult) -> some View {
        HStack(spacing: Brand.Spacing.sm) {
            VStack(alignment: .leading, spacing: 1) {
                Text(player.displayName)
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(Brand.textPrimary)
                Text(subtitle(player))
                    .brandFont(.caption)
                    .foregroundStyle(Brand.textSecondary)
            }
            Spacer()
            if player.hasNotes {
                Image(systemName: "note.text")
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityLabel("Has a note")
            }
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(Brand.textSecondary)
        }
        .frame(minHeight: Brand.Layout.comfortableTapTarget)
        .contentShape(Rectangle())
    }

    private func subtitle(_ p: PlayerSearchResult) -> String {
        var parts: [String] = []
        if let junior = p.juniorLine { parts.append(junior) }
        if let r = p.adultRating, let bucket = NTRPRating(rating: r) { parts.append(bucket.label) }
        parts.append(p.isMember ? "Member" : "Non-member")
        if !p.isActive { parts.append("Inactive") }
        if p.waiverAccepted == false { parts.append("Waiver not signed") }
        if let n = p.levelNote, !n.isEmpty { parts.append(n) }
        return parts.joined(separator: ", ")
    }

    private func search() {
        let inactive = includeInactive
        found.search(query) { try await AdminRepository.searchPlayers($0, includeInactive: inactive) }
    }
}

/// A switch that shows what the server holds, or the tap on its way to it:
/// one that did not save goes back, instead of standing on a value nobody has.
struct SavedSwitch: Equatable {
    private(set) var saved: Bool
    private(set) var pending: Bool?

    init(_ saved: Bool) { self.saved = saved }

    var shown: Bool { pending ?? saved }

    /// False when there is nothing to send: no change, or one already out.
    mutating func begin(_ value: Bool) -> Bool {
        guard pending == nil, value != saved else { return false }
        pending = value
        return true
    }

    mutating func didSave() {
        saved = shown
        pending = nil
    }

    /// `truth`: the server's value read back, since a save whose answer was
    /// lost may have gone through; nil when that could not be read either.
    /// True when the server holds what she asked for: it did save.
    @discardableResult
    mutating func didFail(truth: Bool?) -> Bool {
        let asked = pending
        saved = truth ?? saved
        pending = nil
        return truth != nil && truth == asked
    }
}

/// The taps on a player's page: one at a time, and what the last came to.
@MainActor
@Observable
final class PlayerPageModel {
    enum Card { case switches, levels, note }
    struct Said: Equatable { let card: Card; let text: String; let failed: Bool }

    private(set) var isMember: SavedSwitch
    private(set) var isActive: SavedSwitch
    private(set) var busy = false
    /// What the last tap came to, said beside the card it was on.
    private(set) var said: Said?
    /// Tells the list behind that something saved.
    private let onChange: () -> Void

    init(isMember: Bool, isActive: Bool, onChange: @escaping () -> Void) {
        self.isMember = SavedSwitch(isMember)
        self.isActive = SavedSwitch(isActive)
        self.onChange = onChange
    }

    func setMember(_ on: Bool, save: @escaping () async throws -> Void, truth: @escaping () async -> Bool?) {
        flip(\.isMember, on, save, truth)
    }

    func setActive(_ on: Bool, save: @escaping () async throws -> Void, truth: @escaping () async -> Bool?) {
        flip(\.isActive, on, save, truth)
    }

    private func flip(_ which: ReferenceWritableKeyPath<PlayerPageModel, SavedSwitch>, _ on: Bool,
                      _ save: @escaping () async throws -> Void, _ truth: @escaping () async -> Bool?) {
        guard !busy, self[keyPath: which].begin(on) else { return }
        perform(.switches) {
            do {
                try await save()
                self[keyPath: which].didSave()
            } catch {
                let held = await truth()
                if !self[keyPath: which].didFail(truth: held) { throw error }
            }
        }
    }

    func perform(_ card: Card, _ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        said = nil
        Task {
            do {
                try await work()
                said = Said(card: card, text: "Saved.", failed: false)
                onChange()
            } catch {
                said = Said(card: card, text: ServerRefusal.saveLine(for: error), failed: true)
            }
            busy = false
        }
    }
}

/// One player, from Tara's side. Membership and active status are single
/// switches; the note is free text saved on demand, never on every keystroke,
/// because a half-typed note is not a note.
/// Not private: a level request's notification opens it (NotificationRouter).
struct PlayerAdminDetailView: View {
    let player: PlayerSearchResult

    @Environment(\.dismiss) private var dismiss
    @State private var model: PlayerPageModel
    @State private var note = PrivateNoteDraft()
    @State private var noteFailed = false
    @State private var confirmDiscard = false
    @State private var loadFailed = false
    /// Their history at a glance (decision 0027 §1), read each time the page
    /// opens; nil until it arrives, and stays nil if it cannot be read.
    @State private var history: PlayerHistory?
    /// This player's level requests and approvals (decision 0048).
    @State private var levels: [AdminLevelApproval] = []
    /// Message them, whatever clinic they are or are not in (20261107000002).
    @State private var messaging = false
    /// The account's phone and holder (PlayerContact); nil until read.
    @State private var contact: PlayerContact?
    @State private var contactLoaded = false
    @State private var contactFailed = false

    init(player: PlayerSearchResult, onChange: @escaping () -> Void) {
        self.player = player
        _model = State(initialValue: PlayerPageModel(isMember: player.isMember, isActive: player.isActive, onChange: onChange))
    }

    var body: some View {
        ZStack {
            Brand.surfaceGradient.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
                        Text(player.displayName)
                            .brandFont(.title)
                            .foregroundStyle(Brand.textPrimary)
                        // Tara, 2026-11-09: "would be great to have their cell
                        // number under name", "if something happens need to text
                        // parents immediate". The account's number: a junior's is
                        // the parent's, and the label says so.
                        phoneLine
                        if let junior = player.juniorLine {
                            Text(junior)
                                .brandFont(.subheadline)
                                .foregroundStyle(Brand.textSecondary)
                                .accessibilityIdentifier("admin.player.junior")
                        }
                        if let r = player.adultRating, let bucket = NTRPRating(rating: r) {
                            Text("Rating \(bucket.label)")
                                .brandFont(.subheadline)
                                .foregroundStyle(Brand.textSecondary)
                        }
                        // Decision 0013: "Both". The note at level entry, in the
                        // player's own words, next to the rating here and on the roster.
                        if let n = player.levelNote, !n.isEmpty {
                            Text("“\(n)”")
                                .brandFont(.body)
                                .foregroundStyle(Brand.textPrimary)
                                .accessibilityIdentifier("admin.player.levelNote")
                        }
                        Text(player.waiverAccepted == true ? "Waiver signed" : "Waiver not signed")
                            .brandFont(.caption)
                            .foregroundStyle(player.waiverAccepted == true ? Brand.Status.youreIn.ink : Brand.Status.canceled.ink)
                        // The same line as under their name in a Player Pool,
                        // and the day of the last clinic they played.
                        if let history {
                            Text(history.line)
                                .brandFont(.caption)
                                .foregroundStyle(Brand.textSecondary)
                                .accessibilityIdentifier("admin.player.history")
                            if let last = history.lastPlayedLine() {
                                Text(last)
                                    .brandFont(.caption)
                                    .foregroundStyle(Brand.textSecondary)
                                    .accessibilityIdentifier("admin.player.lastPlayed")
                            }
                        }
                    }

                    if loadFailed {
                        Text("Couldn't load everything.")
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                    }

                    // Tara, 2026-11-06: "Allow me to send a message to anyone
                    // whenever they are".
                    Button { messaging = true } label: {
                        Label("Message \(player.firstName)", systemImage: "bubble.left")
                            .brandFont(.chip)
                            .foregroundStyle(Brand.textOnNavy)
                            .padding(.horizontal, Brand.Spacing.sm)
                            .frame(minHeight: Brand.Layout.minTapTarget)
                            .background(Capsule().fill(Brand.navy))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("admin.player.message")
                    .sheet(isPresented: $messaging) {
                        MessagePlayerSheet(playerId: player.id, name: player.displayName)
                    }

                    VStack(spacing: 0) {
                        Toggle("Member", isOn: Binding(get: { model.isMember.shown }, set: { setMember($0) }))
                            .tint(Brand.navy)
                            .accessibilityIdentifier("admin.player.member")
                            .frame(minHeight: Brand.Layout.comfortableTapTarget)
                        Divider().background(Brand.hairline)
                        Toggle("Active", isOn: Binding(get: { model.isActive.shown }, set: { setActive($0) }))
                            .tint(Brand.navy)
                            .accessibilityIdentifier("admin.player.active")
                            .frame(minHeight: Brand.Layout.comfortableTapTarget)
                    }
                    .disabled(model.busy)
                    .brandFont(.body)
                    .padding(.horizontal, Brand.Spacing.cardPadding)
                    .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
                    saidLine(.switches)

                    // Adults only: a child's level is the program (0065).
                    if player.kind != "junior" { levelCard }
                    saidLine(.levels)

                    VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                        Text("Private note")
                            .brandFont(.bodyEmphasis)
                            .foregroundStyle(Brand.textPrimary)
                        Text("Only you can see this.")
                            .brandFont(.caption)
                            .foregroundStyle(Brand.textSecondary)
                        // Never an empty box for a note that did not load:
                        // saving it empty deletes the note.
                        if note.isLoaded {
                            TextEditor(text: $note.text)
                                .brandFont(.body)
                                .frame(minHeight: 120)
                                .padding(Brand.Spacing.xs)
                                .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.sm).stroke(Brand.border, lineWidth: Brand.Layout.borderWidth))
                                .accessibilityIdentifier("admin.player.note")
                                .accessibilityLabel("Private note")

                            Button {
                                model.perform(.note) {
                                    let body = note.text
                                    try await AdminRepository.setPlayerNote(player.id, body: body)
                                    note.didSave(body)
                                }
                            } label: {
                                Text("Save note")
                                    .brandFont(.button)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: Brand.Layout.comfortableTapTarget)
                                    .foregroundStyle(Brand.textOnNavy)
                                    .background(
                                        RoundedRectangle(cornerRadius: Brand.Radius.sm)
                                            .fill(note.canSave && !model.busy ? Brand.navy : Brand.disabled)
                                    )
                            }
                            .buttonStyle(.plain)
                            .disabled(!note.canSave || model.busy)
                            .accessibilityIdentifier("admin.player.saveNote")
                        } else if noteFailed {
                            Text("Couldn't load the note.")
                                .brandFont(.subheadline)
                                .foregroundStyle(Brand.Status.canceled.ink)
                                .accessibilityIdentifier("admin.player.noteFailed")
                            Button("Try again") { Task { await loadNote() } }
                                .brandFont(.button)
                                .foregroundStyle(Brand.navy)
                                .frame(minHeight: Brand.Layout.minTapTarget)
                        } else {
                            ProgressView().frame(maxWidth: .infinity)
                        }
                    }

                    saidLine(.note)
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .crispTopEdge()
        .navyTitle("Player")
        .navigationBarTitleDisplayMode(.inline)
        // A note she typed and did not save: Back asks before it goes.
        .navigationBarBackButtonHidden(note.canSave)
        .toolbar {
            if note.canSave {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back") { confirmDiscard = true }
                        .tint(Brand.textOnNavy)
                        .accessibilityIdentifier("admin.player.back")
                }
                .onNavy()
            }
        }
        .keepsUnsaved(note.canSave, asking: $confirmDiscard, question: "Discard this note?") { dismiss() }
        .task {
            if !contactLoaded {
                // A failed read is said, never shown as "No phone number".
                do { contact = try await AdminRepository.playerContact(player.id); contactFailed = false }
                catch { contactFailed = true }
                contactLoaded = true
            }
            loadFailed = false
            async let pastRead = AdminRepository.playerHistory(player: player.id)
            await loadLevels()
            // Their line is left out rather than wrong, and said.
            do { history = try await pastRead } catch { loadFailed = true }
        }
        // On its own, so a slow history read never holds up the note.
        .task { await loadNote() }
    }

    private func loadNote() async {
        guard !note.isLoaded else { return }
        do { note.loaded(try await AdminRepository.playerNote(player.id)); noteFailed = false }
        catch { noteFailed = true }
    }

    /// "Phone 704-555-0101" with Text and Call, or "No phone number". Shown
    /// once the account is read; nothing while it loads.
    @ViewBuilder private var phoneLine: some View {
        if contactFailed {
            Text("Couldn't load the phone number.")
                .brandFont(.subheadline)
                .foregroundStyle(Brand.Status.canceled.ink)
        } else if contactLoaded {
            let phone = contact?.accounts?.phone?.trimmingCharacters(in: .whitespaces)
            let label = PlayerPhone.label(kind: player.kind, playerFirst: player.firstName, playerLast: player.lastName,
                                          holderFirst: contact?.accounts?.firstName, holderLast: contact?.accounts?.lastName)
            if let phone, !phone.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(label): \(phone)")
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.textPrimary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("admin.player.phone")
                    HStack(spacing: Brand.Spacing.sm) {
                        if let text = PlayerPhone.textURL(phone) {
                            Link(destination: text) {
                                Label("Text", systemImage: "message")
                                    .brandFont(.chip)
                                    .foregroundStyle(Brand.textOnNavy)
                                    .padding(.horizontal, Brand.Spacing.sm)
                                    .frame(minHeight: Brand.Layout.minTapTarget)
                                    .background(Capsule().fill(Brand.navy))
                            }
                            .accessibilityIdentifier("admin.player.text")
                        }
                        if let call = PlayerPhone.callURL(phone) {
                            Link(destination: call) {
                                Label("Call", systemImage: "phone")
                                    .brandFont(.chip)
                                    .foregroundStyle(Brand.navy)
                                    .padding(.horizontal, Brand.Spacing.sm)
                                    .frame(minHeight: Brand.Layout.minTapTarget)
                                    .background(Capsule().fill(Brand.surfaceRaised))
                                    .overlay(Capsule().stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
                            }
                            .accessibilityIdentifier("admin.player.call")
                        }
                    }
                }
            } else {
                Text("No phone number")
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityIdentifier("admin.player.phone")
            }
        }
    }

    private func loadLevels() async {
        do {
            levels = try await AdminRepository.levelApprovals()
                .filter { $0.playerId == player.id }.sorted { $0.level < $1.level }
        } catch { loadFailed = true }
    }

    /// Levels she could approve them for: above their rating, up to 5.0.
    private var approvableLevels: [Double] {
        let floor = player.adultRating ?? 2.0
        return stride(from: 2.5, through: 5.0, by: 0.5).filter { lvl in
            lvl > floor && !levels.contains { $0.level == lvl && !$0.isRequest }
        }
    }

    /// Decision 0048. Tara's line, "Approved to attend: Ladies 3.0+", with
    /// Remove; a request with Approve and Decline; and Approve for, so she
    /// can approve straight from the profile with no request first.
    @ViewBuilder private var levelCard: some View {
        if !levels.isEmpty || !approvableLevels.isEmpty {
            VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                ForEach(levels) { row in
                    HStack(spacing: Brand.Spacing.sm) {
                        Text(row.isRequest ? "Asks for \(row.label)" : LevelGate.approvedLine(label: row.label))
                            .brandFont(.body)
                            .foregroundStyle(Brand.textPrimary)
                        Spacer(minLength: 0)
                        if row.isRequest {
                            levelButton("Approve", id: "admin.player.levelApprove") { try await set(row.level, true) }
                            levelButton("Decline", id: "admin.player.levelDecline") { try await set(row.level, false) }
                        } else {
                            levelButton("Remove", id: "admin.player.levelRemove") { try await set(row.level, false) }
                        }
                    }
                    .frame(minHeight: Brand.Layout.minTapTarget)
                }
                if !approvableLevels.isEmpty {
                    Menu {
                        ForEach(approvableLevels, id: \.self) { lvl in
                            Button(LevelGate.label(level: lvl, gender: player.gender)) {
                                model.perform(.levels) { try await set(lvl, true) }
                            }
                        }
                    } label: {
                        Text("Approve for")
                            .brandFont(.button)
                            .foregroundStyle(Brand.navy)
                            .frame(minHeight: Brand.Layout.minTapTarget)
                    }
                    // As every other control here: a tap while one is on its
                    // way would do nothing, without a word.
                    .disabled(model.busy)
                    .accessibilityIdentifier("admin.player.levelApproveFor")
                }
            }
            .padding(.horizontal, Brand.Spacing.cardPadding)
            .padding(.vertical, Brand.Spacing.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
        }
    }

    private func set(_ level: Double, _ approved: Bool) async throws {
        try await AdminRepository.setLevelApproval(playerId: player.id, level: level, approved: approved)
        await loadLevels()
    }

    private func levelButton(_ title: String, id: String, _ work: @escaping () async throws -> Void) -> some View {
        Button { model.perform(.levels, work) } label: {
            Text(title)
                .brandFont(.chip)
                .foregroundStyle(Brand.navy)
                .frame(minHeight: Brand.Layout.minTapTarget)
        }
        .buttonStyle(.plain)
        .disabled(model.busy)
        .accessibilityIdentifier(id)
    }

    private func setMember(_ on: Bool) {
        model.setMember(on, save: { try await AdminRepository.setMembership(player.id, isMember: on) },
                        truth: { await onServer()?.isMember })
    }

    private func setActive(_ on: Bool) {
        model.setActive(on, save: { try await AdminRepository.setActive(player.id, isActive: on) },
                        truth: { await onServer()?.isActive })
    }

    /// The player as the server has them now; nil when it cannot be read.
    private func onServer() async -> PlayerProfile? {
        try? await AdminRepository.players(ids: [player.id]).first
    }

    /// "Saved.", or why not, under the card the tap was on.
    @ViewBuilder private func saidLine(_ card: PlayerPageModel.Card) -> some View {
        if let said = model.said, said.card == card {
            Text(said.text)
                .brandFont(.subheadline)
                .foregroundStyle(said.failed ? Brand.Status.canceled.ink : Brand.textSecondary)
                .accessibilityIdentifier(said.failed ? "admin.player.failed" : "admin.player.saved")
        }
    }
}
