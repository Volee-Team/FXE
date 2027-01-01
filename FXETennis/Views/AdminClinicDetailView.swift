//
//  AdminClinicDetailView.swift
//  FXETennis
//
//  Tara's operating screen for one clinic. The guide's Screen 14: "This is
//  Tara's primary operating screen for one clinic. Most work should happen here
//  without navigating through multiple menus."
//
//  Her lists in the order she works them: You're In! (with her guests), the
//  Waitlist in registration order, Response Needed, late requests, Canceled.
//
//  HARD RULE 2: Tara picks every Waitlist move by hand and nothing is ever
//  auto-promoted. Before clinic day her tap is Move In and the player is in;
//  on the day it is an invitation they accept (decision 0047).
//
//  The app never blocks her at capacity: it shows the count and asks once
//  (ClinicFull). It is her program.
//

import SwiftUI

/// What the page reads, as parameters so a failed read can be tested without
/// a network (AdminClinicModelTests); `.live` is the app's.
struct AdminClinicReads: Sendable {
    var roster: @Sendable (UUID) async throws -> [RosterEntry] = { try await AdminRepository.roster(clinic: $0) }
    var clinic: @Sendable (UUID) async throws -> ClinicAdmin? = { try await AdminRepository.clinic($0) }
    var guests: @Sendable (UUID) async throws -> [ClinicGuest] = { try await AdminRepository.guests(clinics: [$0]) }
    var rounds: @Sendable (UUID) async throws -> [RoundSpot] = { try await RoundsRepository.rounds(clinic: $0) }
    var lateRequests: @Sendable (UUID) async throws -> [LateRequest] = { try await AdminRepository.pendingLateRequests(clinic: $0) }
    var players: @Sendable ([UUID]) async throws -> [PlayerProfile] = { try await AdminRepository.players(ids: $0) }
    var history: @Sendable ([UUID]) async throws -> [PlayerHistory] = { try await AdminRepository.playerHistory(players: $0) }
    var feesDue: @Sendable (UUID) async throws -> [FeeDue] = { try await AdminRepository.feesDue(clinic: $0) }
    var zelleAllowed: @Sendable () async throws -> Bool = { try await AdminRepository.zelleAllowed() }
    var cutoffHours: @Sendable () async throws -> Int = { try await RegistrationRepository.cancelCutoffHours() }

    static let live = AdminClinicReads()
}

@MainActor
@Observable
final class AdminClinicModel {
    var roster: [RosterEntry] = []
    /// The roster was read at least once: until then no list says it is empty.
    private(set) var loaded = false
    var guestsLoaded: Bool { loads.shownLoad(.guests) > 0 }
    /// The roster can be here before the guests, who count too: until they
    /// have answered, one way or the other, "11/12" could be a full clinic.
    var countsKnown: Bool { loaded && (guestsLoaded || loads.missed.contains(.guests)) }
    /// What could not be read. What was on screen stays.
    /// A row whose status this version does not know is in no section, so it
    /// is said too.
    var loadLine: String? {
        loads.missed.count > 1 || roster.contains { $0.registration.status == .unknown } ? "Couldn't load everything." : loads.missed.first?.line
    }
    /// Taps that did not go through, one per row.
    var failures = ActionFailures()
    /// Rows with an action in flight, so a row can disable just itself; the
    /// clinic's own id for its price, rain, Private, guests and Cancel.
    private(set) var busy: Set<UUID> = []
    /// Something was changed here that the list behind must show.
    private(set) var changed = false
    /// Tells the list behind; set while the page is closed.
    private var tell: (() async -> Void)?

    /// The clinic as it is now (its prices, the rain half and Private can
    /// change on this page); the row she opened until the first load.
    private(set) var clinic: ClinicAdmin
    private let reads: AdminClinicReads
    private var loads = LatestLoad<Part>()

    private enum Part {
        case roster, guests, fees, rounds, clinic, asks, askers, history, settings

        /// Said when this alone could not be read.
        var line: String {
            switch self {
            case .roster: "Couldn't load the roster."
            case .guests: "Couldn't load guests."
            case .fees: "Couldn't load charges."
            case .rounds: "Couldn't load the rounds."
            case .clinic: "Couldn't load this clinic."
            case .asks, .askers, .history, .settings: "Couldn't load everything."
            }
        }
    }

    init(clinic: ClinicAdmin, reads: AdminClinicReads = .live) {
        self.clinic = clinic
        self.reads = reads
    }

    /// Court order, no court last: the list IS her court sheet.
    var youreIn: [RosterEntry] {
        roster.filter { $0.registration.status == .in_ }
            .sorted { ($0.registration.courtNumber ?? 99, $0.displayName) < ($1.registration.courtNumber ?? 99, $1.displayName) }
    }
    var pool: [RosterEntry] { roster.filter { $0.registration.status == .pool } }
    var responseNeeded: [RosterEntry] { roster.filter { $0.registration.status == .responseNeeded } }
    var canceled: [RosterEntry] { roster.filter { $0.registration.status == .canceled } }
    var lateRequests: [(request: LateRequest, player: PlayerProfile?)] = []
    /// A late request waiting on "Your clinic is full".
    struct LateFull: Equatable { let id: UUID; let name: String?; let question: String }
    var lateFull: LateFull?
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
    /// The two settings do not change while she is on a page: read once.
    private var settingsRead = false
    /// Each Waitlist player's history (decision 0027 §1), by player id:
    /// the line under the name that makes choosing who to invite one look.
    var history: [UUID: PlayerHistory] = [:]
    /// Who owes a fee now, by registration id (admin_fees_due,
    /// 20261002000001). Decision 0037: Tara charges each person on her own
    /// tap, so a row gets a Charge button exactly when it is in here.
    var feesDue: [UUID: FeeDue] = [:]

    /// The clinic is over: the roster becomes the charge sheet. Came /
    /// No-show, Remove and Charge sit on a line under each name.
    func isOver(now: Date = Date()) -> Bool { !clinic.isCanceled && clinic.endsAt < now }

    /// Came / No-show means something once the clinic has started.
    func hasStarted(now: Date = Date()) -> Bool { clinic.startsAt <= now }

    /// Late cancel (20260927100002) is offered on a You're In! row inside the
    /// cutoff or later, on a clinic that is not canceled, while the row holds
    /// no live charge. The server enforces all three; this decides the menu.
    func canLateCancel(_ entry: RosterEntry, now: Date = Date()) -> Bool {
        !clinic.isCanceled
            && entry.registration.status == .in_
            && !entry.registration.hasLiveCharge
            && CancelPolicy.isInsideCutoff(startsAt: clinic.startsAt, cutoffHours: cutoffHours, now: now)
    }

    /// Her Waitlist button: Move In before clinic day, Invite on it (decision
    /// 0047), by the same cutoff the server reads.
    func movesIn(now: Date = .now) -> Bool {
        ServiceWeek.isBeforeClinicDay(clinic.startsAt, cutoffHours: cutoffHours, now: now)
    }

    /// Moves after every load, done or failed: the page scrolls to a
    /// notification's section after the first.
    private(set) var loadCount = 0

    func load() async {
        let mine = loads.start()
        let id = clinic.id
        let reads = reads
        let needsSettings = !settingsRead
        let needsRounds = is105
        async let rosterRead = try? reads.roster(id)
        async let clinicRead = try? reads.clinic(id)
        // On its own: Move In asks "your clinic is full" from this count.
        async let guestsDone: Void = readGuests(mine)
        async let roundsRead = needsRounds ? try? reads.rounds(id) : []
        async let asksRead = try? reads.lateRequests(id)
        async let feesRead = try? reads.feesDue(id)
        async let zelleRead = needsSettings ? try? reads.zelleAllowed() : nil
        async let cutoffRead = needsSettings ? try? reads.cutoffHours() : nil

        // The roster draws as soon as it is here; a slow read below must not
        // hide it. A fee read with the roster before it stands only on a row
        // that has not changed since, so Charge never sits on someone just
        // charged.
        let newRoster = await rosterRead
        if let rows = loads.take(mine, .roster, newRoster) {
            if loads.shownLoad(.fees) < mine {
                let before = Dictionary(roster.map { ($0.id, $0.registration) }, uniquingKeysWith: { first, _ in first })
                let same = Set(rows.filter { before[$0.id] == $0.registration }.map(\.id))
                feesDue = feesDue.filter { same.contains($0.key) }
            }
            roster = rows
            loaded = true
        }

        // Two reads need another's answer first: the Waitlist's history, and
        // the names on the late requests.
        let newAsks = await asksRead
        let waiting = Array(Set((newRoster ?? roster).filter { $0.registration.status == .pool }.map(\.registration.playerId)))
        let askers = Array(Set((newAsks ?? []).map(\.playerId)))
        async let historyRead = waiting.isEmpty ? [] : try? reads.history(waiting)
        async let askersRead = askers.isEmpty ? [] : try? reads.players(askers)
        let (newHistory, newAskers) = await (historyRead, askersRead)
        let (newClinic, newRounds, newFees) = await (clinicRead, roundsRead, feesRead)
        await guestsDone
        let (newZelle, newCutoff) = await (zelleRead, cutoffRead)

        guard loads.isLive(mine) else { return }
        defer { loadCount &+= 1 }

        // A read that failed keeps what was on screen, and is said (loadLine).
        // Fees older than the roster on screen could name someone charged
        // between the two.
        if mine >= loads.shownLoad(.roster) {
            if let rows = loads.take(mine, .fees, newFees) {
                feesDue = Dictionary(rows.map { ($0.registrationId, $0) }, uniquingKeysWith: { first, _ in first })
            } else if loads.missed.contains(.fees) {
                // The one that is not kept: an old Charge button could stand
                // on someone just charged.
                feesDue = [:]
            }
        }
        if let rows = loads.take(mine, .rounds, newRounds) { rounds = rows }
        if let row = loads.take(mine, .clinic, newClinic) { clinic = row }
        if let rows = loads.take(mine, .asks, newAsks) {
            let known = lateRequests.compactMap(\.player) + (newAskers ?? [])
            let byId = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
            lateRequests = rows.map { ($0, byId[$0.playerId]) }
        }
        _ = loads.take(mine, .askers, newAskers)
        if let rows = loads.take(mine, .history, newHistory) {
            history = Dictionary(rows.map { ($0.playerId, $0) }, uniquingKeysWith: { first, _ in first })
        }
        if needsSettings {
            if let newZelle { zelleAllowed = newZelle }
            if let newCutoff { cutoffHours = newCutoff }
            if newZelle != nil && newCutoff != nil { settingsRead = true }
        }
        _ = loads.take(mine, .settings, settingsRead ? true : nil)
    }

    private func readGuests(_ load: Int) async {
        let answer = try? await reads.guests(clinic.id)
        if let rows = loads.take(load, .guests, answer) { guests = rows }
    }

    /// Runs one action on one row, then reads it all again: the server
    /// decides what the row becomes (a player may accept while Tara cancels),
    /// so nothing is guessed here. After a failure too: the usual reason is
    /// that the row had already changed, or that the answer was lost.
    ///
    /// `saved` puts a price or a switch that did save on the page at once, so
    /// a reload that fails cannot leave the old one showing. `row`: whose
    /// failure it is, when that is not `id`.
    func perform(_ id: UUID, row: AnyHashable? = nil, who: String? = nil, saved: (inout ClinicAdmin) -> Void = { _ in },
                 _ work: () async throws -> Void) async {
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        let row = row ?? AnyHashable(id)
        failures.clear(row)
        do {
            try await work()
            saved(&clinic)
            didChange(id)
        } catch {
            failures.add(row, who: who, ServerRefusal.line(for: error, ServerRefusal.tara))
            if ServerRefusal.mayHaveLanded(error) { didChange(id) }
        }
        await load()
    }

    /// A guest by name. The clinic is busy meanwhile, but the failure is the
    /// guest's own: adding the next one must not erase it.
    func addGuest(first: String, last: String,
                  _ send: (UUID, String, String) async throws -> Void = { try await AdminRepository.addGuest(clinic: $0, first: $1, last: $2) }) async {
        let first = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = last.trimmingCharacters(in: .whitespacesAndNewlines)
        failures.clear("guest")
        guard !first.isEmpty, !last.isEmpty else {
            failures.add("guest", "Enter a first and last name.")
            return
        }
        let name = "\(first) \(last)", id = clinic.id
        await perform(id, row: "guest \(name.lowercased())", who: name) { try await send(id, first, last) }
    }

    /// Put them in, for someone asking late. On a full clinic the server says
    /// so and nobody moves: the question goes up, and her yes sends it again
    /// (decision 0072).
    func approveLate(_ request: UUID, name: String?, evenIfFull: Bool = false,
                     _ send: (UUID, Bool) async throws -> Void = { try await AdminRepository.resolveLateRequest(id: $0, approve: true, evenIfFull: $1) }) async {
        lateFull = nil
        var asked: LateFull?
        await perform(request, who: name) {
            do { try await send(request, evenIfFull) } catch {
                guard !evenIfFull, let question = ClinicFull.question(.add, name: name ?? "this player", refusal: error) else { throw error }
                asked = LateFull(id: request, name: name, question: question)
            }
        }
        // Asked once the row is free again: while the page reloads, `perform`
        // would drop her yes without a word.
        if let asked { lateFull = asked }
    }

    /// Cancels the clinic; nil when it is canceled, else why not. Already
    /// canceled (the laptop, or a first try whose answer was lost) is done.
    func cancelClinic(_ work: () async throws -> Void) async -> String? {
        guard busy.insert(clinic.id).inserted else { return "That didn't go through." }
        defer { busy.remove(clinic.id) }
        do { try await work() } catch {
            if ServerRefusal.code(error) != "already_canceled" {
                if ServerRefusal.mayHaveLanded(error) {
                    didChange(clinic.id)
                    // Not waited for: she reads what went wrong meanwhile.
                    Task { await load() }
                }
                return ServerRefusal.line(for: error, ["message_too_long": "Keep the message under 500 characters."])
            }
        }
        didChange(clinic.id)
        return nil
    }

    /// The invite sheet changed the roster.
    func didInvite() async {
        didChange()
        await load()
    }

    /// Something changed, or may have. What `id` (a row, or the clinic for
    /// everyone) owes was read before it, so no Charge there until the fees
    /// are read again.
    private func didChange(_ id: UUID? = nil) {
        loads.dropStarted()
        if id == clinic.id { feesDue = [:] } else if let id { feesDue[id] = nil }
        changed = true
        tellIfClosed()
    }

    /// The page is closing: the list behind hears of a change now, or as soon
    /// as an answer still on its way arrives.
    func closed(tell: @escaping () async -> Void) {
        self.tell = tell
        tellIfClosed()
    }

    /// Back on screen (another tab, and back): tell at the next close again.
    func opened() { tell = nil }

    private func tellIfClosed() {
        guard changed, let tell else { return }
        changed = false
        Task { await tell() }
    }

    /// The rain question, and who it will not touch (admin_set_rain_half
    /// skips anyone paid, charged, or priced by hand).
    var rainQuestion: String {
        let question = clinic.rainHalf == true
            ? "Charge the full price again for \(clinic.name)?"
            : "Charge everyone who came half for \(clinic.name)? No-shows and late cancels still pay in full."
        let fixed = youreIn.filter {
            let r = $0.registration
            return r.noShow != true && (r.paid || r.hasLiveCharge || r.priceSetByAdmin == true)
        }.count
        if fixed == 0 { return question }
        return question + (fixed == 1
            ? " 1 player already charged, paid or priced by hand won't change."
            : " \(fixed) players already charged, paid or priced by hand won't change.")
    }
}

struct AdminClinicDetailView: View {
    private var clinic: ClinicAdmin { model.clinic }
    /// Called as the page closes, when something on it changed.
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
    /// Put anyone in, as on the laptop.
    @State private var addingPlayer = false
    @State private var changingCloses = false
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
        self.focus = focus
        self.onChanged = onChanged
        _model = State(initialValue: AdminClinicModel(clinic: clinic))
    }

    /// The page, then her guest, price and rounds dialogs (decisions 0052 to
    /// 0054) as a second step: in one expression the compiler on CI's Mac
    /// gave up type-checking it (2026-11-09).
    var body: some View {
        extrasDialogs(page)
            .actionFailures($model.failures)
            .onAppear { model.opened() }
            .onDisappear { model.closed(tell: onChanged) }
    }

    private var page: some View {
        ZStack {
            CourtBackdrop()

            ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    header

                    if let line = model.loadLine {
                        Text(line)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                            .accessibilityIdentifier("admin.loadLine")
                    }
                    if !model.loaded && model.loadLine == nil { PlaceholderRows() }

                    rosterSection(
                        Brand.Status.youreIn, model.youreIn,
                        empty: model.guestsLoaded ? "Nobody is in yet." : "",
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
                guard let focus, model.loaded, !focused else { return }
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
                                .disabled(!model.countsKnown)
                        }
                        Button("Add a Player") { addingPlayer = true }
                            .disabled(!model.countsKnown)
                        // Someone who isn't in the app (decision 0052).
                        Button("Add guest") { guestFirst = ""; guestLast = ""; addingGuest = true }
                            .disabled(!model.countsKnown)
                        // Her rate, any time, and the rain half (decision
                        // 0053): the laptop's two buttons.
                        Button("Change price") {
                            memberText = DollarsInput.text(clinic.memberPriceCents)
                            nonmemberText = DollarsInput.text(clinic.nonmemberPriceCents)
                            pricing = true
                        }
                        Button(clinic.rainHalf == true ? "Back to full price" : "Charge half (rain)") { confirmRain = true }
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
                    .disabled(model.busy.contains(clinic.id))
                }
                .onNavy()
            }
        }
        // Canceling tells everyone in You're In!, the Waitlist and Response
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
                // Her words stay in the box until it is canceled: a failure
                // must not cost her what she typed.
                Task {
                    let id = clinic.id, message = cancelMessage
                    cancelError = await model.cancelClinic {
                        try await AdminRepository.cancelClinic(id, message: message)
                    }
                    if cancelError == nil { cancelMessage = ""; dismiss() }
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
                    Task { await model.perform(entry.id, who: entry.displayName) {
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
                    Task { await model.perform(entry.id, who: entry.displayName) {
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
                await model.didInvite()
            }
        }
        .sheet(item: $messaging) { target in
            MessageClinicSheet(clinic: clinic, unpaidCount: model.unpaidCount, zelleAllowed: model.zelleAllowed,
                               roster: model.messageable, startWith: target.startWith)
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
            if clinic.isPrivate == true { PrivateChip() }
            if clinic.status != "canceled" { privateToggle }

            if let closes = clinic.closesAt, SignUpClose.canChange(clinic) {
                Button { changingCloses = true } label: {
                    HStack(spacing: Brand.Spacing.xs) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Sign-up closes").brandFont(.caption).foregroundStyle(Brand.textSecondary)
                            Text(SignUpClose.line(closes)).brandFont(.subheadline).foregroundStyle(Brand.textPrimary)
                        }
                        Spacer(minLength: Brand.Spacing.xs)
                        Image(systemName: "chevron.right").foregroundStyle(Brand.textSecondary)
                    }
                    .padding(.horizontal, Brand.Spacing.sm)
                    .padding(.vertical, Brand.Spacing.xs)
                    .frame(minHeight: Brand.Layout.comfortableTapTarget)
                    .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.sm))
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radius.sm).stroke(Brand.hairline))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("admin.closes")
            }

            if model.countsKnown {
              HStack(spacing: Brand.Spacing.sm) {
                CountPill(status: .youreIn, count: model.taken, capacity: clinic.internalCapacity)
                CountPill(status: .playerPool, count: model.pool.count)
                if !model.responseNeeded.isEmpty {
                    CountPill(status: .responseNeeded, count: model.responseNeeded.count)
                }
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
                                remindNote = ServerRefusal.messageLine(for: error)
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
                if model.loaded {
                    Text("\(entries.count + guests.count)")
                        .brandFont(.chip)
                        .foregroundStyle(Brand.textSecondary)
                        .accessibilityIdentifier("roster.count")
                }
            }

            if entries.isEmpty && guests.isEmpty {
                if model.loaded && !empty.isEmpty {
                    Text(empty)
                        .brandFont(.body)
                        .foregroundStyle(Brand.textSecondary)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        // The Waitlist's rows carry the player's history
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
    /// screen she uses most. On a full clinic the server asks her first.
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
                                Text(item.player?.fullName ?? "Unknown player")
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
                                Task { await model.perform(item.request.id, who: item.player?.fullName) {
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
                                    Task { await model.approveLate(item.request.id, name: item.player?.fullName) }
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

    /// Name and subtitle, with the Waitlist's queue number when asked for:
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

    /// "Fri, Nov 27, 7:45 AM", like the page's other times.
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
                Task { await model.perform(entry.id, who: entry.displayName) {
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
                Task { await model.perform(entry.id, who: entry.displayName) {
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
    /// goes through. Stripe's reason is in Action Needed.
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
            CourtChoices { assign(entry, $0) }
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
        guard court != entry.registration.courtNumber else { return }
        Task { await model.perform(entry.id, who: entry.displayName) {
            try await AdminRepository.assignCourt(registration: entry.id, court: court)
        } }
    }

    /// A You're In! row's controls. Before the clinic ends: court, Paid
    /// (while Zelle is allowed), and Came / No-show once it has started. After (decision 0037): each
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
                if model.hasStarted() { noShowToggle(entry) }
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
                    Task { await model.perform(entry.id, who: entry.displayName) {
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
            Task { await model.perform(entry.id, who: entry.displayName) {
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
            Task { await model.perform(entry.id, who: entry.displayName) {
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
        .disabled(!model.countsKnown || model.busy.contains(entry.id))
        .accessibilityIdentifier("admin.invite")
        .accessibilityLabel(movesIn ? "Move \(entry.displayName) in" : "Invite \(entry.displayName)")
    }

    private func invite(_ entry: RosterEntry) {
        Task { await model.perform(entry.id, who: entry.displayName) {
            try await AdminRepository.invite(registration: entry.id)
        } }
    }

    /// Before clinic day the button puts the player straight into You're In!
    /// with her "You're all set" message; on the day it is an invitation they
    /// accept (decision 0047).
    private var movesIn: Bool { model.movesIn() }

    /// Off the Waitlist, behind the same confirmation as You're In!'s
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
            Task { await model.perform(entry.id, who: entry.displayName) {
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
        .sheet(isPresented: $addingPlayer) {
            InvitePlayerSheet(clinic: clinic, inCount: model.taken, onClinic: model.onClinic, placing: true) {
                await model.didInvite()
            }
        }
        .sheet(isPresented: $changingCloses) {
            SignUpClosesSheet(clinic: clinic, when: dateLine) { await model.didInvite() }
        }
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
        // Put them in on a full clinic (decision 0072): the same question.
        .confirmationDialog(
            model.lateFull?.question ?? "",
            isPresented: Binding(get: { model.lateFull != nil }, set: { if !$0 { model.lateFull = nil } }),
            titleVisibility: .visible,
            presenting: model.lateFull
        ) { asked in
            Button("Add") { Task { await model.approveLate(asked.id, name: asked.name, evenIfFull: true) } }
            Button("Cancel", role: .cancel) { model.lateFull = nil }
        }
        .confirmationDialog(
            "Remove \(removingGuest?.displayName ?? "this guest") from \(clinic.name)?",
            isPresented: Binding(get: { removingGuest != nil }, set: { if !$0 { removingGuest = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let g = removingGuest {
                    Task { await model.perform(g.id, who: g.displayName) { try await AdminRepository.removeGuest(g.id) } }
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
                    model.failures.add(clinic.id, "Enter a price above $0.")
                    return
                }
                let id = clinic.id
                Task { await model.perform(id, saved: { $0.memberPriceCents = m; $0.nonmemberPriceCents = n }) {
                    try await AdminRepository.setClinicPrices(clinic: id, memberCents: m, nonmemberCents: n)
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
            model.rainQuestion,
            isPresented: $confirmRain, titleVisibility: .visible
        ) {
            Button(clinic.rainHalf == true ? "Back to full price" : "Charge half (rain)") {
                let on = clinic.rainHalf != true, id = clinic.id
                Task { await model.perform(id, saved: { $0.rainHalf = on }) { try await AdminRepository.setRainHalf(clinic: id, on: on) } }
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
                        Task { await model.perform(entry.id, who: entry.displayName) { try await AdminRepository.setRegistrationPrice(entry.id, cents: cents) } }
                    } else {
                        model.failures.add(entry.id, who: entry.displayName, "Enter a price above $0.")
                    }
                }
                priceFor = nil
            }
            if priceFor?.registration.priceSetByAdmin == true {
                Button("Use the clinic's price") {
                    if let entry = priceFor {
                        Task { await model.perform(entry.id, who: entry.displayName) { try await AdminRepository.setRegistrationPrice(entry.id, cents: nil) } }
                    }
                    priceFor = nil
                }
            }
            Button("Cancel", role: .cancel) { priceFor = nil }
        } message: {
            Text("Only this player pays it. A clinic price change or half price leaves it alone.")
        }
        .sheet(isPresented: $showRounds) {
            RoundsSheet(clinicId: clinic.id, clinicName: clinic.name, people: model.roundPeople, editable: true,
                        onSaved: { await model.load() },
                        loadPeople: { [id = clinic.id] in try await RoundsRepository.people(clinic: id) })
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
                    CourtChoices { assignGuest(guest, $0) }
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
        guard court != guest.courtNumber else { return }
        Task { await model.perform(guest.id, who: guest.displayName) { try await AdminRepository.setGuestCourt(guest.id, court: court) } }
    }

    private func addGuest() {
        let first = guestFirst, last = guestLast
        Task { await model.addGuest(first: first, last: last) }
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
    /// contrast over the court backdrop.
    private var privateToggle: some View {
        Toggle(isOn: Binding(
            get: { clinic.isPrivate == true },
            set: { on in
                let id = clinic.id
                Task { await model.perform(id, saved: { $0.isPrivate = on }) {
                    try await AdminRepository.setClinicPrivate(clinic: id, isPrivate: on)
                } }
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
        let c = clinic
        guard let m = c.memberPriceCents, let n = c.nonmemberPriceCents else { return "" }
        if c.rainHalf == true {
            return "\(Int((Double(m) / 2).rounded()).centsAsPrice) member / \(Int((Double(n) / 2).rounded()).centsAsPrice) non-member (half, rain)"
        }
        return "\(m.centsAsPrice) member / \(n.centsAsPrice) non-member"
    }

    private var dateLine: String {
        clinic.startsAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        + ", "
        + clinic.startsAt.formatted(.dateTime.hour().minute())
        + " to "
        + clinic.endsAt.formatted(.dateTime.hour().minute())
    }
}

/// "No court" and the five courts, for every court menu.
struct CourtChoices: View {
    let pick: (Int?) -> Void

    var body: some View {
        Button("No court") { pick(nil) }
        ForEach(Array(Rounds.courts), id: \.self) { n in
            Button("Court \(n)") { pick(n) }
        }
    }
}
