//
//  AdminClinicDetailView.swift
//  FXETennis
//
//  Tara's operating screen for one clinic. The guide's Screen 14: "This is
//  Tara's primary operating screen for one clinic. Most work should happen here
//  without navigating through multiple menus."
//
//  Three lists in the order she works them, per the guide:
//    You're In!        name, member status, rating, Paid checkbox
//    Player Pool       registration ORDER visible, with an Invite button
//    Response Needed   invitation sent time, with Cancel Invitation
//
//  HARD RULE 2 IS THE WHOLE DESIGN. Tara picks every invitation by hand and
//  nothing is ever auto-promoted. Inviting does NOT confirm anyone: it moves
//  them to Response Needed and they must accept. The guide is explicit that
//  "Selecting a player from Player Pool never instantly confirms them."
//
//  The app also never blocks her. `for-tara.md` question 4 asked whether it
//  should stop her inviting past capacity; her answer was no. So the count is
//  shown and the button stays enabled. It is her program.
//

import SwiftUI

@MainActor
@Observable
final class AdminClinicModel {
    var roster: [RosterEntry] = []
    var loading = false
    var error: String?
    /// Registration ids with an action in flight, so a row can disable just
    /// itself rather than freezing the whole screen.
    var busy: Set<UUID> = []

    let clinic: ClinicAdmin
    init(clinic: ClinicAdmin) { self.clinic = clinic }

    /// Court order, no court last: the list IS her court sheet.
    var youreIn: [RosterEntry] {
        roster.filter { $0.registration.status == .in_ }
            .sorted { ($0.registration.courtNumber ?? 99, $0.displayName) < ($1.registration.courtNumber ?? 99, $1.displayName) }
    }
    var pool: [RosterEntry] { roster.filter { $0.registration.status == .pool } }
    var responseNeeded: [RosterEntry] { roster.filter { $0.registration.status == .responseNeeded } }
    var canceled: [RosterEntry] { roster.filter { $0.registration.status == .canceled } }
    var lateRequests: [(request: LateRequest, player: PlayerProfile?)] = []
    var unpaidCount: Int { youreIn.filter { !$0.registration.paid }.count }
    /// Who "One player" can reach: everyone on the clinic who is not canceled,
    /// You're In! first, as the lists read; one row per player.
    var messageable: [RosterEntry] {
        var seen = Set<UUID>()
        return (youreIn + pool + responseNeeded).filter { seen.insert($0.registration.playerId).inserted }
    }
    /// Player ids already on the clinic (In, Waitlist or invited): the invite
    /// sheet marks them instead of letting the server refuse.
    var onClinic: Set<UUID> { Set((youreIn + pool + responseNeeded).map(\.registration.playerId)) }
    /// Her guests (decision 0052): in You're In!, after the players.
    var guests: [ClinicGuest] = []
    /// The clinic as it is now (its prices and the rain half can change on
    /// this page); the row she opened until the first load.
    var current: ClinicAdmin?
    var live: ClinicAdmin { current ?? clinic }
    /// The 105 rounds (decision 0054, item 8), when this is a 105.
    var rounds: [RoundSpot] = []
    var is105: Bool { Rounds.is105(name: clinic.name, category: clinic.category) }
    /// You're In! plus guests: what the server counts against capacity
    /// (clinic_taken), and what her count and the full question show.
    var taken: Int { youreIn.count + guests.count }
    /// Tara's "clinic is full" question (ClinicFull).
    var isFull: Bool { ClinicFull.isFull(inCount: taken, capacity: clinic.internalCapacity) }
    /// Who a round can be picked from: You're In! then the guests.
    var roundPeople: [RoundPerson] {
        youreIn.map { RoundPerson(id: $0.id, name: $0.displayName, isGuest: false) }
            + guests.map { RoundPerson(id: $0.id, name: $0.displayName, isGuest: true) }
    }
    /// Decision 0013: false, so Paid/Unpaid and the reminder stay hidden.
    var zelleAllowed = false
    /// app_settings.cancel_cutoff_hours (3, decision 0013), for Late cancel.
    var cutoffHours = 3
    /// Each Player Pool player's history (decision 0027 §1), by player id:
    /// the line under the name that makes choosing who to invite one look.
    var history: [UUID: PlayerHistory] = [:]
    /// Who owes a fee now, by registration id (admin_fees_due,
    /// 20261002000001). Decision 0037: Tara charges each person on her own
    /// tap, so a row gets a Charge button exactly when it is in here.
    var feesDue: [UUID: FeeDue] = [:]

    /// The clinic is over: the roster becomes the charge sheet. Came /
    /// No-show, Remove and Charge sit on a line under each name.
    func isOver(now: Date = Date()) -> Bool { !clinic.isCanceled && clinic.endsAt < now }

    /// Late cancel (20260927100002) is offered on a You're In! row inside the
    /// cutoff or later, on a clinic that is not canceled, while the row holds
    /// no live charge. The server enforces all three; this decides the menu.
    func canLateCancel(_ entry: RosterEntry, now: Date = Date()) -> Bool {
        !clinic.isCanceled
            && entry.registration.status == .in_
            && !entry.registration.hasLiveCharge
            && CancelPolicy.isInsideCutoff(startsAt: clinic.startsAt, cutoffHours: cutoffHours, now: now)
    }

    /// Moves after every load, done or failed: the page scrolls to a
    /// notification's section after the first.
    private(set) var loadCount = 0

    func load() async {
        loading = true
        defer { loading = false; loadCount &+= 1 }
        do {
            roster = try await AdminRepository.roster(clinic: clinic.id)
            zelleAllowed = (try? await AdminRepository.zelleAllowed()) ?? false
            cutoffHours = (try? await RegistrationRepository.cancelCutoffHours()) ?? 3
            // Guests count toward the clinic's total, so a failed read is
            // said rather than shown as none (the charges line below).
            var guestsLine: String?
            do { guests = try await AdminRepository.guests(clinic: clinic.id) } catch { guestsLine = "Couldn't load guests." }
            if let fresh = try? await AdminRepository.clinic(clinic.id) { current = fresh }
            if is105 { rounds = (try? await RoundsRepository.rounds(clinic: clinic.id)) ?? rounds }
            let asks = (try? await AdminRepository.pendingLateRequests(clinic: clinic.id)) ?? []
            let people = (try? await AdminRepository.players(ids: asks.map(\.playerId))) ?? []
            let byId = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
            lateRequests = asks.map { ($0, byId[$0.playerId]) }
            // One call for the whole Pool. Read leniently: without it a row
            // simply shows no history line, and the roster still works.
            let poolIds = Array(Set(pool.map(\.registration.playerId)))
            let rows = (try? await AdminRepository.playerHistory(players: poolIds)) ?? []
            history = Dictionary(rows.map { ($0.playerId, $0) }, uniquingKeysWith: { first, _ in first })
            // Leniently, so the roster still works, but said: with no line, a
            // failed read looked exactly like nobody owing (audit 2026-10-12).
            // The laptop's words for the same.
            var chargesLine: String?
            do {
                let due = try await AdminRepository.feesDue(clinic: clinic.id)
                feesDue = Dictionary(due.map { ($0.registrationId, $0) }, uniquingKeysWith: { first, _ in first })
            } catch {
                feesDue = [:]
                chargesLine = "Couldn't load charges."
            }
            error = chargesLine ?? guestsLine
        } catch {
            self.error = "Couldn't load the roster. Pull to refresh."
        }
    }

    /// Runs one roster action and reloads.
    ///
    /// Always reloads from the server rather than mutating the local array: the
    /// server decides the resulting status (a race with the player accepting is
    /// real and named in CLAUDE.md), so guessing locally would show Tara a state
    /// the database disagrees with.
    func perform(_ id: UUID, _ work: @escaping () async throws -> Void) async {
        busy.insert(id)
        defer { busy.remove(id) }
        do {
            try await work()
            await load()
        } catch {
            let message = Self.message(for: error)
            // A row that changed under her (hard rule 3): show the latest,
            // then say so. load() clears the error, so the words go last.
            if message == Self.changedUnderYou { await load() }
            self.error = message
        }
    }

    static let changedUnderYou = "That just changed. Here's the latest."

    /// The server's named refusals in words (20260927100001/2); anything
    /// else is most likely the connection.
    static func message(for error: Error) -> String {
        let e = String(describing: error)
        if e.contains("charged_refund_first") { return "Already charged: refund it first." }
        if e.contains("not_late_yet") { return "Not late yet." }
        if e.contains("clinic_canceled") { return "That clinic is canceled." }
        if e.contains("no_card_on_file") { return "No card on file for that player." }
        if e.contains("payments_disabled") { return "Payments are switched off." }
        if e.contains("clinic_not_over") { return "The clinic hasn't ended yet." }
        if e.contains("not_owed") || e.contains("already_charged") || e.contains("not_waivable") { return changedUnderYou }
        if e.contains("registration_not_in") || e.contains("already_canceled") { return changedUnderYou }
        // Guests, prices and rounds (decision 0054).
        return ClinicExtrasError.message(error)
    }
}

struct AdminClinicDetailView: View {
    let clinic: ClinicAdmin
    /// Called after a change the list behind this screen must reflect.
    let onChanged: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var confirmCancelClinic = false
    @State private var cancelMessage = ""
    @State private var removing: RosterEntry?
    @State private var lateCanceling: RosterEntry?
    @State private var lateNote = ""
    @State private var cancelError: String?
    @State private var model: AdminClinicModel
    /// Message Players, open. `startWith` is set when she taps a name on the
    /// roster: the sheet opens on "One player" with that player chosen (Tara,
    /// 2026-11-23: "find myself wanting to click on name in clinic list and
    /// send them a message"). One value, not a flag plus a player: with
    /// sheet(isPresented:) the sheet was built before the tapped player
    /// reached it and opened on Everyone (CI, 2026-11-27, testAdminE2).
    @State private var messaging: MessageTarget?
    struct MessageTarget: Identifiable {
        let id = UUID()
        let startWith: UUID?
    }
    /// A Waitlist Invite / Move In waiting on "Your clinic is full" (item 5).
    @State private var fullFor: RosterEntry?
    /// Invite anyone, not only the Waitlist (item 2).
    @State private var invitingAnyone = false
    @State private var confirmRemind = false
    @State private var remindNote: String?
    /// Add guest (decision 0052): her two fields, then the full question.
    @State private var addingGuest = false
    @State private var guestFirst = ""
    @State private var guestLast = ""
    @State private var guestFullFor: String?
    @State private var removingGuest: ClinicGuest?
    /// The clinic's price (decision 0053), as on the laptop.
    @State private var pricing = false
    @State private var memberText = ""
    @State private var nonmemberText = ""
    @State private var confirmRain = false
    /// One player's price (decision 0054, item 10).
    @State private var priceFor: RosterEntry?
    @State private var priceText = ""
    /// The 105 rounds (decision 0054, item 8).
    @State private var showRounds = false

    /// The section a tapped notification is about; the page scrolls to it
    /// once the roster has loaded (Tara, 2026-11-23).
    let focus: AdminClinicFocus?
    @State private var focused = false

    init(clinic: ClinicAdmin, focus: AdminClinicFocus? = nil, onChanged: @escaping () async -> Void = {}) {
        self.clinic = clinic
        self.focus = focus
        self.onChanged = onChanged
        _model = State(initialValue: AdminClinicModel(clinic: clinic))
    }

    /// The page, then her guest, price and rounds dialogs (decisions 0052 to
    /// 0054) as a second step: in one expression the compiler on CI's Mac
    /// gave up type-checking it (2026-11-09).
    var body: some View {
        extrasDialogs(page)
    }

    private var page: some View {
        ZStack {
            CourtBackdrop()

            ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    header

                    if let error = model.error {
                        Text(error)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                    }

                    rosterSection(
                        Brand.Status.youreIn, model.youreIn,
                        empty: "Nobody is in yet.",
                        controlsBelow: model.isOver(),
                        guests: model.guests
                    ) { entry in AnyView(youreInControls(entry)) }
                    .id(AdminClinicFocus.youreIn)

                    rosterSection(
                        Brand.Status.playerPool, model.pool,
                        empty: "The Waitlist is empty.",
                        numbered: true,
                        showsHistory: true
                    ) { entry in
                        // Nothing to invite into, or take out of, once the
                        // clinic is canceled (20260928400001 refuses both).
                        AnyView(Group {
                            if clinic.status != "canceled" {
                                HStack(spacing: Brand.Spacing.xs) { inviteButton(entry); removeFromPoolButton(entry) }
                            }
                        })
                    }
                    .id(AdminClinicFocus.waitlist)

                    rosterSection(
                        Brand.Status.responseNeeded, model.responseNeeded,
                        empty: ""
                    ) { entry in AnyView(cancelInviteButton(entry)) }

                    lateRequestSection
                        .id(AdminClinicFocus.lateRequests)

                    // Canceled stays visible: hard rule 4, and Screen 14 says
                    // "Keep canceled players visible to Tara." A late cancel
                    // says so, with its note, the way the web roster does.
                    if !model.canceled.isEmpty {
                        // A late cancel owes the fee too, charged the same way.
                        rosterSection(Brand.Status.canceled, model.canceled, empty: "") { entry in
                            AnyView(HStack(spacing: Brand.Spacing.xs) {
                                lateLabel(entry)
                                if entry.isFeeWaived {
                                    waivedControl(entry)
                                } else {
                                    if model.isOver() { declinedLabel(entry); chargeControl(entry) }
                                    waiveButton(entry)
                                }
                            })
                        }
                        .id(AdminClinicFocus.canceled)
                    }
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .refreshable { await model.load() }
            // Once, after the first load has drawn the sections.
            .onChange(of: model.loadCount) {
                guard let focus, !focused else { return }
                focused = true
                withAnimation { reader.scrollTo(focus, anchor: .top) }
            }
            }
        }
        .crispTopEdge()
        .navyTitle(clinic.name)
        .toolbar {
            if clinic.status != "canceled" {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        // Tara, 2026-11-06: "Allow me to invite anyone to a
                        // clinic that is not on a waitlist". Only while players
                        // can see it and it has not ended.
                        if clinic.status == "published" && !model.isOver() {
                            Button("Invite a player") { invitingAnyone = true }
                        }
                        // Someone who isn't in the app (decision 0052).
                        Button("Add guest") { guestFirst = ""; guestLast = ""; addingGuest = true }
                        // Her rate, any time, and the rain half (decision
                        // 0053): the laptop's two buttons.
                        Button("Change price") {
                            memberText = DollarsInput.text(model.live.memberPriceCents)
                            nonmemberText = DollarsInput.text(model.live.nonmemberPriceCents)
                            pricing = true
                        }
                        Button(model.live.rainHalf == true ? "Back to full price" : "Charge half (rain)") { confirmRain = true }
                        // Charge clinic was here until 2026-10-02: Tara charges
                        // each person on the row instead (decision 0037).
                        Button("Cancel clinic", role: .destructive) { confirmCancelClinic = true }
                    } label: {
                        // The word, not an ellipsis: a Label in a toolbar renders
                        // icon-only on iOS 26 (seen 09-10), and an unlabelled icon
                        // breaks the icons-with-text rule.
                        Text("More")
                            .brandFont(.button)
                    }
                    .accessibilityIdentifier("admin.more")
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
        }
        // Canceling tells everyone in You're In!, the Player Pool and Response
        // Needed, and anyone still asking to get in. A confirmation with the
        // consequence spelled out, because a courtside mis-tap must not send
        // that message. Tara, 2026-11-23: "when canceling, allow me to send a
        // message when I cancel", so the alert takes her words (optional).
        .alert(
            "Cancel \(clinic.name)?",
            isPresented: $confirmCancelClinic
        ) {
            TextField("Message to players (optional)", text: $cancelMessage, axis: .vertical)
                .accessibilityIdentifier("admin.cancel.message")
            Button("Cancel clinic", role: .destructive) {
                let message = cancelMessage
                cancelMessage = ""
                Task {
                    do {
                        try await AdminRepository.cancelClinic(clinic.id, message: message)
                        await onChanged()
                        dismiss()
                    } catch {
                        cancelError = String(describing: error).contains("message_too_long")
                            ? "Keep the message under 500 characters."
                            : "That didn't save. Check your connection and try again."
                    }
                }
            }
            Button("Keep the clinic", role: .cancel) { cancelMessage = "" }
        } message: {
            Text("Everyone registered, waiting or asking to get in is told.")
        }
        .confirmationDialog(
            "Remove \(removing?.displayName ?? "this player") from \(clinic.name)?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let entry = removing {
                    Task { await model.perform(entry.id) {
                        try await RegistrationRepository.cancelRegistration(registrationId: entry.id)
                    } }
                }
                removing = nil
            }
            Button("Keep", role: .cancel) { removing = nil }
        }
        // Late cancel (20260927100002): the player told Tara inside the
        // cutoff. An alert, not a confirmation dialog, because it carries the
        // optional note the web roster shows beside "Fee applies".
        .alert(
            "Late cancel \(lateCanceling?.displayName ?? "this player")?",
            isPresented: Binding(get: { lateCanceling != nil }, set: { if !$0 { lateCanceling = nil } })
        ) {
            TextField("Note (optional)", text: $lateNote)
            Button("Late cancel", role: .destructive) {
                if let entry = lateCanceling {
                    let note = lateNote
                    Task { await model.perform(entry.id) {
                        try await AdminRepository.markLateCancel(registration: entry.id, note: note)
                    } }
                }
                lateCanceling = nil
            }
            Button("Keep", role: .cancel) { lateCanceling = nil }
        } message: {
            Text("The fee applies.")
        }
        .alert("Couldn't cancel", isPresented: Binding(get: { cancelError != nil }, set: { if !$0 { cancelError = nil } })) {
            Button("OK") { cancelError = nil }
        } message: { Text(cancelError ?? "") }
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        // The roster as it is now when Tara comes back to the app (MVP audit item 8).
        .reloadOnForeground { await model.load() }
        .confirmationDialog(
            fullFor.map { ClinicFull.question(movesIn ? .moveIn : .invite, name: $0.displayName,
                                              inCount: model.taken, capacity: clinic.internalCapacity ?? 0) } ?? "",
            isPresented: Binding(get: { fullFor != nil }, set: { if !$0 { fullFor = nil } }),
            titleVisibility: .visible
        ) {
            Button(movesIn ? "Move In" : "Invite") {
                if let entry = fullFor { invite(entry) }
                fullFor = nil
            }
            Button("Cancel", role: .cancel) { fullFor = nil }
        }
        .sheet(isPresented: $invitingAnyone) {
            InvitePlayerSheet(clinic: clinic, inCount: model.taken, onClinic: model.onClinic) {
                await model.load()
            }
        }
        .sheet(item: $messaging) { target in
            MessageClinicSheet(clinic: clinic, unpaidCount: model.unpaidCount, roster: model.messageable,
                               startWith: target.startWith)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(dateLine)
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textSecondary)
                .accessibilityIdentifier("roster.dateLine")

            // Admin-only counts, with capacity. Shown so Tara can decide, never
            // to stop her deciding.
            // Her prices, halved while it rains (the laptop's line). On the
            // raised surface, like the pro's empty-clinic line: straight on
            // the court backdrop it failed the iOS 18 contrast audit in grey
            // and in the primary ink alike (2026-11-09).
            Text(priceLine)
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textPrimary)
                .padding(.horizontal, Brand.Spacing.xs)
                .padding(.vertical, 3)
                .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                .accessibilityIdentifier("admin.priceLine")

            // Decision 0062, Tara 2026-11-23: "private events/clinics and
            // allow me to privately invite people to that clinic". Listed
            // only to who she invites or adds; switching tells nobody.
            if model.live.isPrivate == true { PrivateChip() }
            if clinic.status != "canceled" { privateToggle }

            HStack(spacing: Brand.Spacing.sm) {
                countPill(Brand.Status.youreIn, model.taken, of: clinic.internalCapacity)
                countPill(Brand.Status.playerPool, model.pool.count, of: nil)
                if !model.responseNeeded.isEmpty {
                    countPill(Brand.Status.responseNeeded, model.responseNeeded.count, of: nil)
                }
            }

            Button {
                messaging = MessageTarget(startWith: nil)
            } label: {
                Label("Message Players", systemImage: "bubble.left.and.bubble.right")
                    .brandFont(.button)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: Brand.Layout.comfortableTapTarget)
                    .foregroundStyle(Brand.textOnNavy)
                    .background(Brand.navy, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("admin.messagePlayers")

            // Tara, 2026-11-06 (item 8): "a place in every 105 on the app for
            // me to make 2-3 rounds of 105". Only on a 105.
            if model.is105 {
                Button {
                    showRounds = true
                } label: {
                    Label("Rounds", systemImage: "square.grid.2x2")
                        .brandFont(.button)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: Brand.Layout.comfortableTapTarget)
                        .foregroundStyle(Brand.navy)
                        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.sm).stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("admin.rounds")
                RoundsSummary(spots: model.rounds)
            }

            // One tap plus a confirmation: it messages several people at once,
            // and a mis-tap standing courtside should not do that.
            if model.zelleAllowed && model.unpaidCount > 0 {
                Button {
                    confirmRemind = true
                } label: {
                    Label("Remind unpaid (\(model.unpaidCount))", systemImage: "bell")
                        .brandFont(.button)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: Brand.Layout.comfortableTapTarget)
                        .foregroundStyle(Brand.navy)
                        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.sm).stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("admin.remindUnpaid")
                .confirmationDialog(
                    "Send a payment reminder to \(model.unpaidCount) unpaid?",
                    isPresented: $confirmRemind, titleVisibility: .visible
                ) {
                    Button("Send reminder") {
                        Task {
                            do {
                                try await AdminRepository.remindUnpaid(clinic: clinic)
                                remindNote = "Reminder sent to \(model.unpaidCount)."
                            } catch {
                                remindNote = "The reminder didn't send. Check your connection and try again."
                            }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }

            if let remindNote {
                Text(remindNote)
                    .brandFont(.caption)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityIdentifier("admin.remindNote")
            }
        }
    }

    private func rosterSection(
        _ status: Brand.Status,
        _ entries: [RosterEntry],
        empty: String,
        numbered: Bool = false,
        showsHistory: Bool = false,
        controlsBelow: Bool = false,
        guests: [ClinicGuest] = [],
        @ViewBuilder trailing: @escaping (RosterEntry) -> AnyView
    ) -> some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            HStack {
                StatusChip(status)
                Spacer()
                Text("\(entries.count + guests.count)")
                    .brandFont(.chip)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityIdentifier("roster.count")
            }

            if entries.isEmpty && guests.isEmpty {
                if !empty.isEmpty {
                    Text(empty)
                        .brandFont(.body)
                        .foregroundStyle(Brand.textSecondary)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        // The Player Pool's rows carry the player's history
                        // (decision 0027 §1); the other lists do not.
                        let history = showsHistory ? model.history[entry.registration.playerId]?.line : nil
                        // Side by side at the usual text sizes, stacked at the
                        // accessibility sizes, as ONE layout whose parts keep
                        // their identity when it changes; a long name wraps.
                        // This was ViewThatFits, which builds two copies of
                        // the row and swaps them as the text grows: Apple's
                        // audit lost each text part way up the sizes and
                        // reported "Dynamic Type partially unsupported" on
                        // every name, court and toggle, found 2026-09-28 the
                        // first time a seeded roster had rows in it (the pro's
                        // Today Drill). The pro's Today tab has the same fix.
                        // controlsBelow: the after-clinic line (Came, Remove,
                        // Charge) is too wide to share a row with a name.
                        let layout = typeSize.isAccessibilitySize || controlsBelow
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Brand.Spacing.xxs))
                            : AnyLayout(HStackLayout(alignment: .center, spacing: Brand.Spacing.sm))
                        layout {
                            // The name opens Message Players on this player,
                            // for anyone the sheet can message (In, Waitlist,
                            // invited).
                            if model.messageable.contains(where: { $0.registration.playerId == entry.registration.playerId }) {
                                Button {
                                    messaging = MessageTarget(startWith: entry.registration.playerId)
                                } label: {
                                    rosterIdentity(entry, index: numbered ? index + 1 : nil, history: history)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("admin.roster.name")
                            } else {
                                rosterIdentity(entry, index: numbered ? index + 1 : nil, history: history)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            trailing(entry)
                        }
                        .padding(.vertical, Brand.Spacing.xs)
                        .frame(minHeight: Brand.Layout.comfortableTapTarget)

                        if entry.id != entries.last?.id || !guests.isEmpty {
                            Divider().background(Brand.hairline)
                        }
                    }
                    // Guests after the players, in the order she added them.
                    ForEach(guests) { guest in
                        guestRow(guest)
                        if guest.id != guests.last?.id {
                            Divider().background(Brand.hairline)
                        }
                    }
                }
                .padding(.horizontal, Brand.Spacing.cardPadding)
                .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
            }
        }
    }

    /// "Can I still get in?" asks, with the two answers Tara can give. Only
    /// shown when there are any: an empty section would be noise on the
    /// screen she uses most. Approving re-checks capacity server-side.
    @ViewBuilder private var lateRequestSection: some View {
        if !model.lateRequests.isEmpty {
            VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                HStack {
                    StatusChip(.responseNeeded)
                    Text("asking to get in")
                        .brandFont(.caption)
                        .foregroundStyle(Brand.textSecondary)
                    Spacer()
                    Text("\(model.lateRequests.count)")
                        .brandFont(.chip)
                        .foregroundStyle(Brand.textSecondary)
                }
                VStack(spacing: 0) {
                    ForEach(model.lateRequests, id: \.request.id) { item in
                        HStack(spacing: Brand.Spacing.sm) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.player.map { "\($0.firstName) \($0.lastName)" } ?? "Unknown player")
                                    .brandFont(.bodyEmphasis)
                                    .foregroundStyle(Brand.textPrimary)
                                if let m = item.request.message, !m.isEmpty {
                                    Text("“\(m)”")
                                        .brandFont(.caption)
                                        .foregroundStyle(Brand.textSecondary)
                                }
                            }
                            Spacer(minLength: Brand.Spacing.xs)
                            Button {
                                Task { await model.perform(item.request.id) {
                                    try await AdminRepository.resolveLateRequest(id: item.request.id, approve: false)
                                } }
                            } label: {
                                Text("No room")
                                    .brandFont(.chip)
                                    .foregroundStyle(Brand.Status.canceled.ink)
                                    .frame(minHeight: Brand.Layout.minTapTarget)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("admin.lateDecline")
                            // Not into a canceled clinic (20260928400001 refuses
                            // it); No room still clears the request.
                            if clinic.status != "canceled" {
                                Button {
                                    Task { await model.perform(item.request.id) {
                                        try await AdminRepository.resolveLateRequest(id: item.request.id, approve: true)
                                    } }
                                } label: {
                                    Text("Put them in")
                                        .brandFont(.chip)
                                        .foregroundStyle(Brand.textOnNavy)
                                        .padding(.horizontal, Brand.Spacing.sm)
                                        .frame(minHeight: Brand.Layout.minTapTarget)
                                        .background(Capsule().fill(Brand.navy))
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("admin.lateApprove")
                            }
                        }
                        .padding(.vertical, Brand.Spacing.xs)
                        .disabled(model.busy.contains(item.request.id))
                        if item.request.id != model.lateRequests.last?.request.id {
                            Divider().background(Brand.hairline)
                        }
                    }
                }
                .padding(.horizontal, Brand.Spacing.cardPadding)
                .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
            }
        }
    }

    /// Name and subtitle, with the Player Pool's queue number when asked for:
    /// the guide requires registration order to be visible, and it is what
    /// makes the queue legible to Tara.
    private func rosterIdentity(_ entry: RosterEntry, index: Int?, history: String? = nil) -> some View {
        HStack(spacing: Brand.Spacing.sm) {
            if let index {
                Text("\(index)")
                    .brandFont(.chip)
                    .foregroundStyle(Brand.textSecondary)
                    .frame(width: 18, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.displayName)
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(Brand.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(entry.subtitle)
                    .brandFont(.caption)
                    .foregroundStyle(Brand.textSecondary)
                // "12 played · 1 no-show · 2 late cancels", or "New".
                if let history {
                    Text(history)
                        .brandFont(.caption)
                        .foregroundStyle(Brand.textSecondary)
                        .accessibilityIdentifier("admin.poolHistory")
                }
                // When they canceled (Tara, 2026-11-27: "can I see when or
                // what time someone canceled").
                if entry.registration.status == .canceled, let at = entry.registration.canceledAt {
                    Text("Canceled \(at.formatted(Self.canceledFormat))")
                        .brandFont(.caption)
                        .foregroundStyle(Brand.textSecondary)
                        .accessibilityIdentifier("admin.canceledAt")
                }
                // A price she typed for this one person (item 10).
                if entry.registration.priceSetByAdmin == true, let cents = entry.registration.priceCentsCharged {
                    Text("Price set: \(cents.centsAsPrice)")
                        .brandFont(.caption)
                        .foregroundStyle(Brand.navy)
                        .accessibilityIdentifier("admin.priceSet")
                }
                // The player's note to her from Register (decision 0039).
                if let note = entry.playerNote {
                    Text(note)
                        .brandFont(.caption)
                        .foregroundStyle(Brand.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("admin.playerNote")
                }
                // The note left with a late cancel, the player's or Tara's.
                if let note = entry.lateNote {
                    Text(note)
                        .brandFont(.caption)
                        .foregroundStyle(Brand.textSecondary)
                        .lineLimit(3)
                }
            }
        }
    }

    /// "Fri, Nov 27, 7:45 AM", in the phone's time zone like the page's
    /// other times.
    private static let canceledFormat = Date.FormatStyle.dateTime
        .weekday(.abbreviated).month(.abbreviated).day().hour().minute()

    /// Tara's red flag on a late cancel in the Canceled list (question 81):
    /// "Late cancellation"; nothing on any other canceled row.
    @ViewBuilder private func lateLabel(_ entry: RosterEntry) -> some View {
        if let label = entry.lateLabel {
            Label(label, systemImage: "flag.fill")
                .brandFont(.chip)
                .foregroundStyle(Brand.Status.canceled.ink)
                .accessibilityIdentifier("admin.lateFlag")
        }
    }

    /// Waive a late cancel's fee, one tap (question 106: a real emergency).
    /// Undo is beside "Fee waived", so a mis-tap costs one more tap.
    @ViewBuilder private func waiveButton(_ entry: RosterEntry) -> some View {
        if entry.canWaive {
            Button {
                Task { await model.perform(entry.id) {
                    try await AdminRepository.setFeeWaived(registration: entry.id, waived: true)
                } }
            } label: {
                Text("Waive")
                    .brandFont(.chip)
                    .foregroundStyle(Brand.navy)
                    .padding(.horizontal, Brand.Spacing.xs)
                    .frame(minHeight: Brand.Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy.contains(entry.id))
            .accessibilityIdentifier("admin.waive")
            .accessibilityLabel("Waive \(entry.displayName)'s fee")
        }
    }

    /// "Fee waived", with Undo.
    private func waivedControl(_ entry: RosterEntry) -> some View {
        HStack(spacing: Brand.Spacing.xs) {
            Text("Fee waived")
                .brandFont(.chip)
                .foregroundStyle(Brand.textSecondary)
                .accessibilityIdentifier("admin.feeWaived")
            Button {
                Task { await model.perform(entry.id) {
                    try await AdminRepository.setFeeWaived(registration: entry.id, waived: false)
                } }
            } label: {
                Text("Undo")
                    .brandFont(.chip)
                    .foregroundStyle(Brand.navy)
                    .padding(.horizontal, Brand.Spacing.xs)
                    .frame(minHeight: Brand.Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy.contains(entry.id))
            .accessibilityIdentifier("admin.unwaive")
        }
    }

    /// A declined card, courtside: the row reads "Declined" until a retry
    /// goes through. The name and Stripe's reason are in Action Needed and in
    /// the summary after Charge clinic.
    @ViewBuilder private func declinedLabel(_ entry: RosterEntry) -> some View {
        if entry.registration.chargeStatus == "failed" {
            Text("Declined")
                .brandFont(.chip)
                .foregroundStyle(Brand.Status.canceled.ink)
        }
    }

    // MARK: - Row actions

    /// Court 1-5 or none. A menu, not a picker wheel: one tap opens, one tap
    /// chooses, standing courtside. The label always shows the current value so
    /// the roster reads as her court sheet without opening anything.
    private func courtMenu(_ entry: RosterEntry) -> some View {
        let current = entry.registration.courtNumber
        return Menu {
            Button("No court") { assign(entry, nil) }
            ForEach(1...5, id: \.self) { n in
                Button("Court \(n)") { assign(entry, n) }
            }
            Divider()
            // A player who told Tara inside the cutoff (a text an hour
            // before): off You're In!, marked late, the fee applies
            // (20260927100002). Only while the server would accept it.
            if model.canLateCancel(entry) {
                Button("Late cancel") { lateNote = ""; lateCanceling = entry }
            }
            if canSetPrice(entry) {
                Button("Set price") { openPrice(entry) }
            }
            // A walk-up placed on the wrong clinic, or a player who told Tara
            // in person. Same RPC the player's own Cancel uses; the row is
            // kept as canceled, never deleted (hard rule 4). Never late, and
            // since 20260927100002 not echoed back as the player canceling.
            // Not on a charged spot: the server refuses it (charged_refund_first,
            // 20260927300002), because the fee would stay taken with nothing
            // on any screen saying a refund is owed. Refund first.
            if !entry.registration.hasLiveCharge {
                Button("Remove from clinic", role: .destructive) { removing = entry }
            }
        } label: {
            Label(current.map { "Court \($0)" } ?? "Court", systemImage: "rectangle.split.2x1")
                .brandFont(.chip)
                .foregroundStyle(current == nil ? Brand.textSecondary : Brand.navy)
                .frame(minHeight: Brand.Layout.minTapTarget)
        }
        .disabled(model.busy.contains(entry.id))
        .accessibilityIdentifier("admin.court")
        .accessibilityLabel("\(entry.displayName), \(current.map { "court \($0)" } ?? "no court"). Tap to change.")
    }

    private func assign(_ entry: RosterEntry, _ court: Int?) {
        Task { await model.perform(entry.id) {
            try await AdminRepository.assignCourt(registration: entry.id, court: court)
        } }
    }

    /// A You're In! row's controls. Before the clinic ends: court, Paid
    /// (while Zelle is allowed), Came / No-show. After (decision 0037): each
    /// name is charged on its own tap, or removed so it never is.
    @ViewBuilder private func youreInControls(_ entry: RosterEntry) -> some View {
        if model.isOver() {
            HStack(spacing: Brand.Spacing.xs) {
                noShowToggle(entry)
                removeButton(entry)
                setPriceButton(entry)
                Spacer(minLength: 0)
                declinedLabel(entry)
                chargeControl(entry)
            }
        } else {
            HStack(spacing: Brand.Spacing.xs) {
                courtMenu(entry)
                if model.zelleAllowed { paidToggle(entry) }
                noShowToggle(entry)
                declinedLabel(entry)
            }
        }
    }

    /// Decision 0037: one person's fee on one tap, no dialog ("charge charge
    /// charge"). Green while owed, "No card" when there is nothing to charge,
    /// "Processing" until Stripe answers, then "Charged". A decline reads Declined beside the
    /// button, which charges again. The server decides who owes
    /// (admin_fees_due); this only draws it.
    @ViewBuilder private func chargeControl(_ entry: RosterEntry) -> some View {
        if let due = model.feesDue[entry.id] {
            if due.hasCard {
                Button {
                    Task { await model.perform(entry.id) {
                        try await AdminRepository.chargePlayer(registration: entry.id)
                    } }
                } label: {
                    Text("Charge \(due.amountCents.centsAsPrice)")
                        .brandFont(.chip)
                        .foregroundStyle(Brand.textOnNavy)
                        .padding(.horizontal, Brand.Spacing.sm)
                        .frame(minHeight: Brand.Layout.minTapTarget)
                        .background(Capsule().fill(Brand.courtText))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.busy.contains(entry.id))
                .accessibilityIdentifier("admin.charge")
                .accessibilityLabel("Charge \(entry.displayName) \(due.amountCents.centsAsPrice)")
            } else {
                Text("No card")
                    .brandFont(.chip)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityIdentifier("admin.noCard")
            }
        } else if entry.registration.chargeStatus == "succeeded" {
            Label("Charged", systemImage: "checkmark.circle.fill")
                .brandFont(.chip)
                .foregroundStyle(Brand.Status.youreIn.ink)
                .accessibilityIdentifier("admin.charged")
        } else if entry.registration.chargeStatus == "refunded" {
            // A full refund (registrations_admin, 20261013000001).
            Text("Refunded")
                .brandFont(.chip)
                .foregroundStyle(Brand.textSecondary)
                .accessibilityIdentifier("admin.charged")
        } else if entry.registration.hasLiveCharge {
            // Queued or with Stripe, not answered yet.
            Text("Processing")
                .brandFont(.chip)
                .foregroundStyle(Brand.textSecondary)
                .accessibilityIdentifier("admin.charged")
        }
    }

    /// Off the roster after the clinic, never charged (Tara, 2026-10-02: the
    /// player who was sick). The same Remove as the Court menu's, behind the
    /// same confirmation; tells the player nothing. Not on a charged row: the
    /// server refuses that (refund first).
    @ViewBuilder private func removeButton(_ entry: RosterEntry) -> some View {
        if !entry.registration.hasLiveCharge {
            Button {
                removing = entry
            } label: {
                Text("Remove")
                    .brandFont(.chip)
                    .foregroundStyle(Brand.Status.canceled.ink)
                    .padding(.horizontal, Brand.Spacing.xs)
                    .frame(minHeight: Brand.Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy.contains(entry.id))
            .accessibilityIdentifier("admin.remove")
            .accessibilityLabel("Remove \(entry.displayName)")
        }
    }

    /// Decision 0012: who did not come. Charged the full fee by the tap.
    private func noShowToggle(_ entry: RosterEntry) -> some View {
        let noShow = entry.registration.noShow ?? false
        return Button {
            Task { await model.perform(entry.id) {
                try await AdminRepository.setNoShow(registration: entry.id, noShow: !noShow)
            } }
        } label: {
            Label(noShow ? "No-show" : "Came", systemImage: noShow ? "person.fill.xmark" : "person.fill.checkmark")
                .brandFont(.chip)
                .foregroundStyle(noShow ? Brand.Status.canceled.ink : Brand.textSecondary)
                .frame(minHeight: Brand.Layout.minTapTarget)
                // The whole 44-point frame is the button, not just the text:
                // a plain button hit-tests its visible pixels, and the audit
                // measured this one at 15 points tall (2026-09-28).
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy.contains(entry.id))
        .accessibilityIdentifier("admin.noShowToggle")
    }

    private func paidToggle(_ entry: RosterEntry) -> some View {
        let paid = entry.registration.paid
        return Button {
            Task { await model.perform(entry.id) {
                try await AdminRepository.setPaid(registration: entry.id, paid: !paid)
            } }
        } label: {
            // Icon PLUS text: an unlabelled checkbox is exactly the case
            // CLAUDE.md's "icons always paired with text labels" rule is for.
            Label(paid ? "Paid" : "Unpaid", systemImage: paid ? "checkmark.circle.fill" : "circle")
                .brandFont(.chip)
                .foregroundStyle(paid ? Brand.Status.youreIn.ink : Brand.textSecondary)
                .frame(minHeight: Brand.Layout.minTapTarget)
        }
        .buttonStyle(.plain)
        .disabled(model.busy.contains(entry.id))
        .accessibilityIdentifier("admin.paidToggle")
        .accessibilityLabel("\(entry.displayName), \(paid ? "paid" : "unpaid"). Tap to change.")
    }

    private func inviteButton(_ entry: RosterEntry) -> some View {
        Button {
            if model.isFull { fullFor = entry } else { invite(entry) }
        } label: {
            Text(movesIn ? "Move In" : "Invite")
                .brandFont(.chip)
                .foregroundStyle(Brand.textOnNavy)
                .padding(.horizontal, Brand.Spacing.sm)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .background(Capsule().fill(Brand.navy))
        }
        .buttonStyle(.plain)
        .disabled(model.busy.contains(entry.id))
        .accessibilityIdentifier("admin.invite")
        .accessibilityLabel(movesIn ? "Move \(entry.displayName) in" : "Invite \(entry.displayName)")
    }

    private func invite(_ entry: RosterEntry) {
        Task { await model.perform(entry.id) {
            try await AdminRepository.invite(registration: entry.id)
        } }
    }

    /// Before clinic day the button puts the player straight into You're In!
    /// with her "You're all set" message; on the day it is an invitation they
    /// accept (decision 0047).
    private var movesIn: Bool { ServiceWeek.isBeforeClinicDay(clinic.startsAt) }

    /// Out of the Player Pool, behind the same confirmation as You're In!'s
    /// Remove. Until 2026-09-28 no screen could do this, so her own "You've
    /// been removed from the Player Pool" (#6, decision 0022) could never be
    /// sent; the server sends it from this same cancel_registration.
    private func removeFromPoolButton(_ entry: RosterEntry) -> some View {
        Button { removing = entry } label: {
            Text("Remove")
                .brandFont(.chip)
                .foregroundStyle(Brand.Status.canceled.ink)
                .padding(.horizontal, Brand.Spacing.xs)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy.contains(entry.id))
        .accessibilityIdentifier("admin.removeFromPool")
        .accessibilityLabel("Remove \(entry.displayName) from the Waitlist")
    }

    private func cancelInviteButton(_ entry: RosterEntry) -> some View {
        Button {
            Task { await model.perform(entry.id) {
                try await AdminRepository.cancelInvitation(registration: entry.id)
            } }
        } label: {
            Text("Cancel Invite")
                .brandFont(.chip)
                .foregroundStyle(Brand.Status.canceled.ink)
                .frame(minHeight: Brand.Layout.minTapTarget)
        }
        .buttonStyle(.plain)
        .disabled(model.busy.contains(entry.id))
        .accessibilityIdentifier("admin.cancelInvite")
        .accessibilityLabel("Cancel the invitation to \(entry.displayName)")
    }

    // MARK: - Guests, prices (decisions 0052 to 0054)

    private func extrasDialogs(_ content: some View) -> some View {
        content
        .alert("Add a guest", isPresented: $addingGuest) {
            TextField("First name", text: $guestFirst)
                .textContentType(.givenName)
            TextField("Last name", text: $guestLast)
                .textContentType(.familyName)
            Button("Add") {
                let name = "\(guestFirst.trimmingCharacters(in: .whitespaces)) \(guestLast.trimmingCharacters(in: .whitespaces))"
                if model.isFull { guestFullFor = name } else { addGuest() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("For someone who isn't in the app. They get no messages and the app never charges them.")
        }
        // "Warn me!" (decision 0054, item 11): the same question as Invite.
        .confirmationDialog(
            guestFullFor.map { ClinicFull.question(.add, name: $0, inCount: model.taken, capacity: clinic.internalCapacity ?? 0) } ?? "",
            isPresented: Binding(get: { guestFullFor != nil }, set: { if !$0 { guestFullFor = nil } }),
            titleVisibility: .visible
        ) {
            Button("Add") { addGuest(); guestFullFor = nil }
            Button("Cancel", role: .cancel) { guestFullFor = nil }
        }
        .confirmationDialog(
            "Remove \(removingGuest?.displayName ?? "this guest") from \(clinic.name)?",
            isPresented: Binding(get: { removingGuest != nil }, set: { if !$0 { removingGuest = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let g = removingGuest {
                    Task { await model.perform(g.id) { try await AdminRepository.removeGuest(g.id) } }
                }
                removingGuest = nil
            }
            Button("Keep", role: .cancel) { removingGuest = nil }
        }
        .alert("Change price", isPresented: $pricing) {
            TextField("Member price", text: $memberText)
                .keyboardType(.decimalPad)
            TextField("Non-member price", text: $nonmemberText)
                .keyboardType(.decimalPad)
            Button("Save") {
                guard let m = DollarsInput.cents(memberText), let n = DollarsInput.cents(nonmemberText) else {
                    model.error = "Enter a price above $0."
                    return
                }
                Task { await model.perform(clinic.id) {
                    try await AdminRepository.setClinicPrices(clinic: clinic.id, memberCents: m, nonmemberCents: n)
                } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everyone not yet charged pays the new price.")
        }
        // Tara, 2026-11-07: "if I could have the option to charge half, then
        // that means everybody would be charged half if it were to rain".
        // The laptop's question, both ways.
        .confirmationDialog(
            model.live.rainHalf == true
                ? "Charge the full price again for \(clinic.name)?"
                : "Charge everyone who came half for \(clinic.name)? No-shows and late cancels still pay in full.",
            isPresented: $confirmRain, titleVisibility: .visible
        ) {
            Button(model.live.rainHalf == true ? "Back to full price" : "Charge half (rain)") {
                let on = model.live.rainHalf != true
                Task { await model.perform(clinic.id) { try await AdminRepository.setRainHalf(clinic: clinic.id, on: on) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        // One person's amount (decision 0054, item 10). Tara, 2026-11-09: "I
        // would type amount: for example 1.5 hour clinic is $28 for non. If
        // we get 45 mins I would charge $14".
        .alert("Price for \(priceFor?.displayName ?? "this player")",
               isPresented: Binding(get: { priceFor != nil }, set: { if !$0 { priceFor = nil } })) {
            TextField("Amount", text: $priceText)
                .keyboardType(.decimalPad)
            Button("Save") {
                if let entry = priceFor {
                    if let cents = DollarsInput.cents(priceText) {
                        Task { await model.perform(entry.id) { try await AdminRepository.setRegistrationPrice(entry.id, cents: cents) } }
                    } else {
                        model.error = "Enter a price above $0."
                    }
                }
                priceFor = nil
            }
            if priceFor?.registration.priceSetByAdmin == true {
                Button("Use the clinic's price") {
                    if let entry = priceFor {
                        Task { await model.perform(entry.id) { try await AdminRepository.setRegistrationPrice(entry.id, cents: nil) } }
                    }
                    priceFor = nil
                }
            }
            Button("Cancel", role: .cancel) { priceFor = nil }
        } message: {
            Text("Only this player pays it. A clinic price change or half price leaves it alone.")
        }
        .sheet(isPresented: $showRounds) {
            RoundsSheet(clinicId: clinic.id, clinicName: clinic.name, people: model.roundPeople, editable: true) {
                await model.load()
            }
        }
    }

    /// A guest in You're In!: the name, a Guest tag, and a Court menu with
    /// the same five courts plus Remove. Nothing that messages or charges:
    /// the app never does either for a guest.
    private func guestRow(_ guest: ClinicGuest) -> some View {
        HStack(spacing: Brand.Spacing.sm) {
            HStack(spacing: Brand.Spacing.xs) {
                Text(guest.displayName)
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(Brand.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Guest")
                    .brandFont(.chip)
                    .foregroundStyle(Brand.textPrimary)
                    .padding(.horizontal, Brand.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Brand.surfaceWarm))
                    .accessibilityIdentifier("admin.guestTag")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if clinic.status != "canceled" {
                Menu {
                    Button("No court") { assignGuest(guest, nil) }
                    ForEach(1...5, id: \.self) { n in
                        Button("Court \(n)") { assignGuest(guest, n) }
                    }
                    Divider()
                    Button("Remove guest", role: .destructive) { removingGuest = guest }
                } label: {
                    Label(guest.courtNumber.map { "Court \($0)" } ?? "Court", systemImage: "rectangle.split.2x1")
                        .brandFont(.chip)
                        .foregroundStyle(guest.courtNumber == nil ? Brand.textSecondary : Brand.navy)
                        .frame(minHeight: Brand.Layout.minTapTarget)
                }
                .disabled(model.busy.contains(guest.id))
                .accessibilityIdentifier("admin.guestCourt")
                .accessibilityLabel("\(guest.displayName), guest, \(guest.courtNumber.map { "court \($0)" } ?? "no court"). Tap to change.")
            }
        }
        .padding(.vertical, Brand.Spacing.xs)
        .frame(minHeight: Brand.Layout.comfortableTapTarget)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("admin.guestRow")
    }

    private func assignGuest(_ guest: ClinicGuest, _ court: Int?) {
        Task { await model.perform(guest.id) { try await AdminRepository.setGuestCourt(guest.id, court: court) } }
    }

    private func addGuest() {
        let first = guestFirst.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = guestLast.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !first.isEmpty, !last.isEmpty else {
            model.error = "Enter a first and last name."
            return
        }
        Task { await model.perform(clinic.id) { try await AdminRepository.addGuest(clinic: clinic.id, first: first, last: last) } }
    }

    /// Item 10: a person who can still owe, nothing taken yet, not marked Paid.
    private func canSetPrice(_ entry: RosterEntry) -> Bool {
        clinic.status != "canceled" && !entry.registration.paid && !entry.registration.hasLiveCharge
    }

    private func openPrice(_ entry: RosterEntry) {
        priceText = entry.registration.priceSetByAdmin == true ? DollarsInput.text(entry.registration.priceCentsCharged) : ""
        priceFor = entry
    }

    /// After the clinic, beside Charge: the usual moment for "they only
    /// stayed an hour".
    @ViewBuilder private func setPriceButton(_ entry: RosterEntry) -> some View {
        if canSetPrice(entry) {
            Button { openPrice(entry) } label: {
                Text("Set price")
                    .brandFont(.chip)
                    .foregroundStyle(Brand.navy)
                    .padding(.horizontal, Brand.Spacing.xs)
                    .frame(minHeight: Brand.Layout.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.busy.contains(entry.id))
            .accessibilityIdentifier("admin.setPrice")
            .accessibilityLabel("Set \(entry.displayName)'s price")
        }
    }

    /// Private on or off. On the raised surface, as the price line, for
    /// contrast over the court backdrop. The list behind reloads too, so its
    /// card shows the chip.
    private var privateToggle: some View {
        Toggle(isOn: Binding(
            get: { model.live.isPrivate == true },
            set: { on in
                Task {
                    await model.perform(clinic.id) {
                        try await AdminRepository.setClinicPrivate(clinic: clinic.id, isPrivate: on)
                    }
                    await onChanged()
                }
            }
        )) {
            Text("Private: only people you invite or add see it")
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textPrimary)
        }
        .tint(Brand.court)
        .disabled(model.busy.contains(clinic.id))
        .padding(.horizontal, Brand.Spacing.xs)
        .padding(.vertical, Brand.Spacing.xxs)
        .frame(minHeight: Brand.Layout.minTapTarget)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
        .accessibilityIdentifier("admin.private")
    }

    /// "$18 member / $23 non-member", halved while it rains: the laptop's
    /// priceLine.
    private var priceLine: String {
        let c = model.live
        guard let m = c.memberPriceCents, let n = c.nonmemberPriceCents else { return "" }
        if c.rainHalf == true {
            return "\(Int((Double(m) / 2).rounded()).centsAsPrice) member / \(Int((Double(n) / 2).rounded()).centsAsPrice) non-member (half, rain)"
        }
        return "\(m.centsAsPrice) member / \(n.centsAsPrice) non-member"
    }

    private func countPill(_ status: Brand.Status, _ n: Int, of capacity: Int?) -> some View {
        Text(capacity.map { "\(status.label) \(n)/\($0)" } ?? "\(status.label) \(n)")
            .brandFont(.chip)
            .foregroundStyle(status.ink)
            .padding(.horizontal, Brand.Spacing.xs)
            .padding(.vertical, 3)
            .background(Capsule().fill(status.tint))
    }

    private var dateLine: String {
        clinic.startsAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        + ", "
        + clinic.startsAt.formatted(.dateTime.hour().minute())
        + " to "
        + clinic.endsAt.formatted(.dateTime.hour().minute())
    }
}

// MARK: - Message sheet

/// Compose a clinic message to one audience. Push only, no duplicate email, and
/// it stays on the clinic page for that audience (decision 0005).
private struct MessageClinicSheet: View {
    let clinic: ClinicAdmin
    let unpaidCount: Int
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
                        ForEach(MessageAudience.allCases) { a in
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
                    Button("Cancel") { dismiss() }
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : "Send") { confirmSend = true }
                        .disabled(sending || body_.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
                self.error = "The message didn't send. Check your connection and try again."
            }
            sending = false
        }
    }
}

/// What Tara reads after Charge clinic. Was "Charged 6. Already charged 0. No
/// card 1.", which she marked Change on 2026-09-22 (decision 0016). Plain
/// sentences, zero counts left out. Chrome, listed for Alex's tick.
///
/// Since 2026-09-27 "Charged" counts what Stripe accepted, not what was
/// queued, and each declined card is named with its reason (the audit found
/// "Charged 6" printed when all six declined). The web admin's
/// chargeSummaryText is the same sentences.
enum ChargeSummary {
    /// One declined card: the cardholder and Stripe's reason in words.
    struct Decline: Equatable, Sendable {
        let name: String
        let reason: String?
    }

    static func text(paid: Int, declined: [Decline] = [], processing: Int = 0, already: Int, noCard: Int) -> String {
        var parts = [paid == 1 ? "Charged 1 card." : "Charged \(paid) cards."]
        for d in declined {
            if let reason = d.reason, !reason.isEmpty {
                parts.append("\(d.name)'s card was declined: \(reason).")
            } else {
                parts.append("\(d.name)'s card was declined.")
            }
        }
        if processing > 0 { parts.append(processing == 1 ? "1 is still processing." : "\(processing) are still processing.") }
        if already > 0 { parts.append(already == 1 ? "1 was already charged." : "\(already) were already charged.") }
        if noCard > 0 { parts.append(noCard == 1 ? "1 player has no card on file." : "\(noCard) players have no card on file.") }
        return parts.joined(separator: " ")
    }

    static func text(_ o: ChargeOutcome) -> String {
        text(paid: o.paid, declined: o.declined, processing: o.processing, already: o.already, noCard: o.noCard)
    }
}

/// What one Charge clinic tap came to, from Stripe's answers.
struct ChargeOutcome: Equatable, Sendable {
    /// One of this clinic's fees that stripe-charge took, named by the ledger.
    struct Fee: Sendable {
        let id: UUID
        let name: String
        let reason: String?
    }

    var paid = 0
    var declined: [ChargeSummary.Decline] = []
    var processing = 0
    var already = 0
    var noCard = 0

    /// `statuses`: Stripe's status per payment id, for every row stripe-charge
    /// took (any clinic). `fees`: this clinic's fees among them. `queued`: rows
    /// this tap created (admin_charge_clinic's `charged`); any Stripe has not
    /// answered for yet count as still processing.
    static func tally(statuses: [UUID: String], fees: [Fee], queued: Int, already: Int, noCard: Int) -> ChargeOutcome {
        var outcome = ChargeOutcome(already: already, noCard: noCard)
        var answered = 0
        for fee in fees {
            guard let status = statuses[fee.id] else { continue }
            answered += 1
            switch status {
            case "succeeded": outcome.paid += 1
            case "failed": outcome.declined.append(.init(name: fee.name, reason: fee.reason))
            default: outcome.processing += 1
            }
        }
        // Queued by this tap, not answered by Stripe yet.
        outcome.processing += max(0, queued - answered)
        return outcome
    }
}
