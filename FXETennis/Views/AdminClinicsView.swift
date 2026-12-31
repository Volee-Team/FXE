//
//  AdminClinicsView.swift
//  FXETennis
//
//  Tara's clinic list: Action Needed, today, upcoming, then the past week.
//  The entry point to the screen where she runs a clinic.
//
//  Counts and capacity are hidden from players (hard rule 1) and shown to
//  her, here and on the clinic page. Never reuse a view from here on a player
//  screen.
//

import SwiftUI

/// What the list reads, as parameters so a failed read can be tested without
/// a network (AdminClinicsModelTests); `.live` is the app's.
struct AdminClinicsReads: Sendable {
    var clinics: @Sendable () async throws -> [ClinicAdmin] = { try await AdminRepository.currentClinics() }
    var clinicsById: @Sendable ([UUID]) async throws -> [ClinicAdmin] = { try await AdminRepository.clinics(ids: $0) }
    var counts: @Sendable ([UUID]) async throws -> [UUID: RosterCounts] = { try await AdminRepository.rosterCounts(clinics: $0) }
    var lateRequests: @Sendable () async throws -> [LateRequest] = { try await AdminRepository.pendingLateRequests() }
    var notices: @Sendable () async throws -> [AdminNotice] = { try await AdminRepository.unreadNotices() }
    var zelleAllowed: @Sendable () async throws -> Bool = { try await AdminRepository.zelleAllowed() }
    var paymentsOn: @Sendable () async throws -> Bool = { try await PaymentsRepository.paymentsEnabled() }
    var moneyClinics: @Sendable () async throws -> [MoneyClinic] = { try await AdminRepository.moneyClinics() }
    var declines: @Sendable () async throws -> [MoneyDecline] = { try await AdminRepository.moneyDeclined() }
    var disputes: @Sendable () async throws -> [MoneyDispute] = { try await AdminRepository.moneyDisputes() }
    var held: @Sendable () async throws -> [HeldCharge] = { try await AdminRepository.heldCharges() }
    var levels: @Sendable () async throws -> [AdminLevelApproval] = { try await AdminRepository.levelApprovals() }
    var programs: @Sendable () async throws -> [AdminProgramApproval] = { try await AdminRepository.programApprovals() }
    var dropins: @Sendable () async throws -> [AdminDropinRequest] = { try await AdminRepository.dropinRequests() }
    var signups: @Sendable () async throws -> [AdminSignupRequest] = { try await AdminRepository.signupRequests() }
    var walkins: @Sendable () async throws -> [AdminWalkin] = { try await AdminRepository.walkins() }
    var decideSignup: @Sendable (UUID, Bool) async throws -> Void = { try await AdminRepository.decideSignup($0, approve: $1) }

    static let live = AdminClinicsReads()
}

@MainActor
@Observable
final class AdminClinicsModel {
    /// Soonest first: the last week on, and older ones that still owe a fee.
    var clinics: [ClinicAdmin] {
        let have = Set(current.map(\.id))
        return (current + older.filter { !have.contains($0.id) }).sorted { $0.startsAt < $1.startsAt }
    }
    private var current: [ClinicAdmin] = []
    private var older: [ClinicAdmin] = []
    var rosterCounts: [UUID: RosterCounts] = [:]
    var lateRequests: [LateRequest] = []
    var notices: [AdminNotice] = []
    /// The clinics were read at least once: until then the page does not say
    /// there are none.
    var loaded: Bool { loads.shownLoad(\.current) > 0 }
    /// What could not be read. The rows it would have replaced stay.
    var loadLine: String? {
        if loads.missed.contains(\.current) { return "Couldn't load clinics." }
        return loads.missed.isEmpty ? nil : "Couldn't load everything."
    }
    var failures = ActionFailures()
    /// Decision 0013: the card is the only way to pay, so "N unpaid" (the
    /// Paid flag, which cannot turn true before a clinic ends) is not shown
    /// while this is false, the same gate as the Unpaid audience.
    var zelleAllowed = false
    /// Money work from the ledger (20260927100003).
    var paymentsOn = false
    var moneyClinics: [MoneyClinic] = []
    var declines: [MoneyDecline] = []
    /// Open chargebacks (20260928200001). Tara answers them in Stripe.
    var disputes: [MoneyDispute] = []
    /// Charges held for her answer (20260927300003).
    var held: [HeldCharge] = []
    /// Players asking for clinics above their rating (decision 0048).
    var levelRequests: [AdminLevelApproval] = []
    /// Parents asking for a juniors program that needs her (decision 0065).
    var programRequests: [AdminProgramApproval] = []
    /// Parents asking to drop a child in to one session class (decision 0063).
    var dropinRequests: [AdminDropinRequest] = []
    /// Sign-ups waiting for her yes or no (decision 0073).
    var signupRequests: [AdminSignupRequest] = []
    /// Children a pro added courtside who are not in the app, so not billed.
    var walkins: [AdminWalkin] = []
    /// Rows with an answer on its way, so a second tap cannot send another.
    private(set) var answering: Set<AnyHashable> = []

    private let reads: AdminClinicsReads
    private var loads = LatestLoad<PartialKeyPath<AdminClinicsModel>>()

    init(reads: AdminClinicsReads = .live) { self.reads = reads }

    /// Clinics that ended with someone who still owes a fee.
    /// Only while payments are on: the tap is the resolving action.
    var uncharged: [MoneyClinic] {
        paymentsOn ? moneyClinics.filter { !$0.canceled && $0.chargeableCount > 0 } : []
    }

    func load(now: Date = .now) async {
        let mine = loads.start()
        async let clinicsRead = try? reads.clinics()
        async let asksRead = try? reads.lateRequests()
        async let noticesRead = try? reads.notices()
        async let zelleRead = try? reads.zelleAllowed()
        async let paymentsRead = try? reads.paymentsOn()
        async let moneyRead = try? reads.moneyClinics()
        async let declinesRead = try? reads.declines()
        async let disputesRead = try? reads.disputes()
        async let heldRead = try? reads.held()
        async let levelsRead = try? reads.levels()
        async let programsRead = try? reads.programs()
        async let dropinsRead = try? reads.dropins()
        async let walkinsRead = try? reads.walkins()
        async let signupsRead = try? reads.signups()  // quiet: LatestLoad counts the failure, and the old list stays

        // The clinics draw as soon as they are here; a slow read below must
        // not hide them.
        let newClinics = await clinicsRead
        keep(newClinics, \.current, mine)
        let shown = newClinics ?? current
        let open = shown.filter { !ClinicCompleted.isClosed(endsAt: $0.endsAt, canceled: $0.isCanceled, now: now) }.map(\.id)
        async let countsRead = try? reads.counts(open)

        // An older clinic that still owes a fee opens from its money row.
        let newMoney = await moneyRead
        // A deleted account's decline is nobody's to fix (20260927300001).
        let newDeclines = await declinesRead?.filter { $0.accountDeleted != true }
        let owing = (newMoney ?? moneyClinics).filter { !$0.canceled && $0.chargeableCount > 0 }.map(\.clinicId)
            + (newDeclines ?? declines).map(\.clinicId)
        let missing = Array(Set(owing).subtracting(shown.map(\.id)))
        async let olderRead = try? reads.clinicsById(missing)
        let (newOlder, newCounts, newPayments) = await (olderRead, countsRead, paymentsRead)
        let rest = await (asksRead, noticesRead, zelleRead, disputesRead, heldRead, levelsRead, programsRead, dropinsRead, walkinsRead, signupsRead)

        keep(newOlder, \.older, mine)
        keep(newCounts.map { rosterCounts.merging($0) { _, new in new } }, \.rosterCounts, mine)
        keep(newMoney, \.moneyClinics, mine)
        keep(newPayments, \.paymentsOn, mine)
        keep(newDeclines, \.declines, mine)
        keep(rest.0, \.lateRequests, mine)
        keep(rest.1, \.notices, mine)
        keep(rest.2, \.zelleAllowed, mine)
        keep(rest.3, \.disputes, mine)
        keep(rest.4, \.held, mine)
        keep(rest.5?.filter(\.isRequest), \.levelRequests, mine)
        keep(rest.6?.filter(\.isRequest), \.programRequests, mine)
        keep(rest.7?.filter { $0.isOpen(now: now) }, \.dropinRequests, mine)
        keep(rest.8, \.walkins, mine)
        keep(rest.9?.filter(\.isRequest), \.signupRequests, mine)
    }

    /// A read that failed keeps what was on screen: an empty Action Needed
    /// must only ever mean there is nothing to do.
    private func keep<T>(_ new: T?, _ path: ReferenceWritableKeyPath<AdminClinicsModel, T>, _ load: Int) {
        if let new = loads.take(load, path, new) { self[keyPath: path] = new }
    }

    /// Tara's Resolved on a declined card (decision 0024, question 83): one
    /// tap, no confirmation, because it moves no money, tells nobody and
    /// leaves the player's card declined; the ledger keeps the charge.
    func resolve(_ decline: MoneyDecline) async {
        guard let payment = decline.paymentId else { return }
        await answer(decline.id, who: decline.displayName) {
            try await AdminRepository.resolveDecline(payment: payment)
            self.declines.removeAll { $0.id == decline.id }
        }
    }

    /// Her answer on a held charge, after she has looked in Stripe.
    func resolve(_ charge: HeldCharge, outcome: String) async {
        await answer(charge.id, who: charge.displayName) {
            try await AdminRepository.resolveHeld(payment: charge.id, outcome: outcome)
            self.held.removeAll { $0.id == charge.id }
        }
    }

    /// Approve or Decline on a level request (decision 0048). Decline only
    /// removes the ask, and the player can ask again.
    func answer(_ request: AdminLevelApproval, approve: Bool) async {
        await answer(request.id, who: request.name) {
            try await AdminRepository.setLevelApproval(playerId: request.playerId, level: request.level, approved: approve)
            self.levelRequests.removeAll { $0.id == request.id }
        }
    }

    func answer(_ request: AdminProgramApproval, approve: Bool) async {
        await answer(request.id, who: request.childName) {
            try await AdminRepository.decideProgramApproval(child: request.playerId, program: request.programId, approve: approve)
            self.programRequests.removeAll { $0.id == request.id }
        }
    }

    func answer(_ request: AdminDropinRequest, approve: Bool) async {
        await answer(request.id, who: PersonName.full(request.childFirstName, request.childLastName)) {
            try await AdminRepository.decideDropin(request.dropinId, approve: approve)
            self.dropinRequests.removeAll { $0.id == request.id }
        }
    }

    /// A yes counts at once on the session's other rows: with one place left,
    /// a second Approve before the reload must still ask about the full session.
    func answer(_ request: AdminSignupRequest, approve: Bool) async {
        await answer(request.id, who: request.childName) {
            try await self.reads.decideSignup(request.signupId, approve)
            self.signupRequests.removeAll { $0.id == request.id }
            if approve {
                for i in self.signupRequests.indices where self.signupRequests[i].sessionId == request.sessionId {
                    self.signupRequests[i].signedUp += 1
                }
            }
        }
    }

    /// One answer on one row, then the list again. The row is held while its
    /// answer is on the way: a second tap on a level request could otherwise
    /// take back the approval the player was just told about. An answered row
    /// goes at once, so a failed reload cannot offer it again.
    func answer(_ row: AnyHashable, who: String? = nil, _ work: () async throws -> Void) async {
        guard answering.insert(row).inserted else { return }
        defer { answering.remove(row) }
        failures.clear(row)
        do {
            try await work()
            loads.dropStarted()
        } catch {
            failures.add(row, who: who, ServerRefusal.line(for: error, ServerRefusal.tara))
        }
        await load()
    }
}

/// A held-charge answer waiting on "Really?".
private struct PendingHeldAnswer {
    let charge: HeldCharge
    let label: String
    let outcome: String
}

/// An answer on a sign-up that asks once more: a no is final for that parent,
/// and a yes can go past the maximum. The laptop asks at the same two.
private struct PendingSignupAnswer {
    let request: AdminSignupRequest
    let approve: Bool
}

struct AdminClinicsView: View {
    /// False when a tapped request opens this page in the bell's stack or an
    /// alert's sheet (NotificationRouter), which brings its own navigation.
    var inTab = true
    @State private var model = AdminClinicsModel()
    @State private var pendingHeldAnswer: PendingHeldAnswer?
    @State private var pendingSignupAnswer: PendingSignupAnswer?
    @State private var showNotices = false

    /// Canceled clinics wait behind Show canceled, as on the laptop
    /// (2026-09-10). Tara, 2026-11-20, of a duplicate she canceled: "I can't
    /// see the canceled coed 105 from my desktop, but I can see it on my
    /// phone". Nothing is deleted (hard rule 4); the switch is remembered.
    @AppStorage("admin.showCanceled") private var showCanceled = false
    private var listed: [ClinicAdmin] {
        showCanceled ? model.clinics : model.clinics.filter { !$0.isCanceled }
    }
    private var hiddenCanceled: Int {
        (today(model.clinics) + upcoming(model.clinics) + past(model.clinics)).filter(\.isCanceled).count
    }

    private func today(_ all: [ClinicAdmin]) -> [ClinicAdmin] {
        all.filter { Calendar.current.isDateInToday($0.startsAt) }
    }
    private func upcoming(_ all: [ClinicAdmin]) -> [ClinicAdmin] {
        all.filter { $0.startsAt > .now && !Calendar.current.isDateInToday($0.startsAt) }
    }
    private var today: [ClinicAdmin] { today(listed) }
    private var upcoming: [ClinicAdmin] { upcoming(listed) }
    /// Only the last 7 days (Tara, 2026-10-19: "she doesn't need to see all
    /// past clinics just maybe the past week"). An older clinic that still
    /// owes a fee stays in Action Needed, which reads its own list.
    private func past(_ all: [ClinicAdmin]) -> [ClinicAdmin] {
        all.filter { PastWeek.contains(endsAt: $0.endsAt) && !Calendar.current.isDateInToday($0.startsAt) }
            .sorted { $0.startsAt > $1.startsAt }
    }
    private var past: [ClinicAdmin] { past(listed) }

    var body: some View {
        Group {
            if inTab {
                NavigationStack { tabPage }
            } else {
                page
                    .crispTopEdge()
                    .navyTitle("Clinics")
            }
        }
        .task { await model.load() }
        .confirmationDialog(pendingHeldAnswer?.label ?? "",
                            isPresented: .init(get: { pendingHeldAnswer != nil }, set: { if !$0 { pendingHeldAnswer = nil } }),
                            titleVisibility: .visible) {
            if let p = pendingHeldAnswer {
                Button("Really?") { Task { await model.resolve(p.charge, outcome: p.outcome) } }
            }
        }
        .confirmationDialog(pendingSignupAnswer.map { $0.approve ? $0.request.fullQuestion : $0.request.childName } ?? "",
                            isPresented: .init(get: { pendingSignupAnswer != nil }, set: { if !$0 { pendingSignupAnswer = nil } }),
                            titleVisibility: .visible, presenting: pendingSignupAnswer) { p in
            if p.approve {
                Button("Approve") { Task { await model.answer(p.request, approve: true); answered() } }
                    .accessibilityIdentifier("admin.signup.confirmApprove")
            } else {
                Button("Really decline?", role: .destructive) { Task { await model.answer(p.request, approve: false); answered() } }
                    .accessibilityIdentifier("admin.signup.confirmDecline")
            }
        }
        // A late request or a reply that came in while the app slept shows
        // when Tara comes back to it (MVP audit item 8).
        .reloadOnForeground { await model.load() }
        // A push landed, or a request was answered on this page opened from
        // its alert: the tab behind it would still show the request.
        .onChange(of: NotificationRouter.shared.reloads) { Task { await model.load() } }
        .sheet(isPresented: $showNotices, onDismiss: { Task { await model.load() } }) {
            NotificationsView()
        }
    }

    private var tabPage: some View {
        page
            .crispTopEdge()
            .bannerTitle("Clinics")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        PlayersDirectoryView()
                    } label: {
                        // The word alone. A Label in a toolbar renders icon-only
                        // on iOS 26 whatever the label style says (seen 09-02),
                        // and an unlabelled icon breaks the icons-with-text rule.
                        Text("Players")
                            .brandFont(.button)
                    }
                    .accessibilityIdentifier("admin.players")
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
                // Final Updates p.2, Admin Panel item 1: "Add Stripe Admin link
                // in the U/I." The web admin's Money tab has had it since
                // 09-22; Tara's courtside surface gets it too. Opens Stripe's
                // own dashboard in Safari, where refunds, disputes and payouts live.
                // Trailing since 2026-09-29: the leading edge holds the page
                // name on the navy banner.
                ToolbarItem(placement: .topBarTrailing) {
                    Link(destination: URL(string: "https://dashboard.stripe.com")!) {
                        Text("Stripe")
                            .brandFont(.button)
                    }
                    .accessibilityIdentifier("admin.stripe")
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
    }

    private var page: some View {
        ZStack {
            CourtBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    if let line = model.loadLine {
                        Text(line)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                            .accessibilityIdentifier("admin.loadLine")
                    }

                    // Action Needed first, always. The guide's dashboard
                    // principle: "The app should surface work. Tara should
                    // not have to remember that somebody canceled, that
                    // invitations are unanswered, or that players remain
                    // unpaid."
                    actionNeeded

                    // Above the clinics, where a long week cannot push it
                    // off the screen (Tara, 2026-12-26: "I don't see juniors
                    // on my phone"). The bar has no room for a third word at
                    // large text sizes.
                    if Club.Features.juniors {
                        NavigationLink {
                            AdminJuniorsView()
                        } label: {
                            NavRowLabel(title: "Juniors", icon: "figure.and.child.holdinghands", navy: false)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("admin.juniors")
                    }

                    if model.loaded {
                        section("Today", today, empty: "No clinics today.")
                        section("Upcoming", upcoming, empty: "Nothing scheduled yet.")
                    } else if model.loadLine == nil {
                        PlaceholderClinicCards()
                    }
                    if !past.isEmpty {
                        section("Past", past, empty: "")
                    }
                    if hiddenCanceled > 0 {
                        Toggle("Show canceled", isOn: $showCanceled)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.textSecondary)
                            .tint(Brand.navy)
                            .accessibilityIdentifier("admin.showCanceled")
                    }
                }
                // Full width even with no row that fills it (a quiet week at a
                // club without juniors).
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Brand.Spacing.pageMargin)
            }
            .refreshable { await model.load() }
        }
        .actionFailures($model.failures)
    }

    private var actionNeeded: some View {
        // The same per-clinic rows the card lists, so a count that only a
        // closed clinic holds cannot raise an empty Action Needed card.
        let waiting = perClinic(openOnly: true) { model.rosterCounts[$0]?.responseNeeded ?? 0 }.reduce(0) { $0 + $1.count }
        // The Paid flag cannot turn true before a clinic ends, so with the card
        // as the only way to pay this always equalled everyone booked (the
        // audit, 2026-09-27). Shown only while Zelle is allowed.
        let unpaid = model.zelleAllowed ? model.rosterCounts.values.reduce(0) { $0 + $1.unpaid } : 0
        let pool = perClinic(openOnly: true) { model.rosterCounts[$0]?.pool ?? 0 }.reduce(0) { $0 + $1.count }

        let asks = perClinic(openOnly: true) { id in model.lateRequests.filter { $0.clinicId == id }.count }.reduce(0) { $0 + $1.count }
        // Opened from the bell, this row would open the bell again.
        let news = inTab ? model.notices.count : 0
        let money = !model.uncharged.isEmpty || !model.declines.isEmpty || !model.disputes.isEmpty || !model.held.isEmpty
        let requests = model.levelRequests.count + model.programRequests.count + model.dropinRequests.count + model.signupRequests.count + model.walkins.count

        return Group {
            if waiting > 0 || unpaid > 0 || pool > 0 || asks > 0 || news > 0 || money || requests > 0 {
                VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                    Text("ACTION NEEDED")
                        .brandFont(.chip)
                        .foregroundStyle(Brand.textSecondary)

                    VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                        // Money first: each row opens its clinic, where each
                        // person is charged on the row (decision 0037).
                        ForEach(model.uncharged) { m in
                            clinicLink(m.clinicId) {
                                needRow(Brand.Status.responseNeeded, "\(m.clinicName) ended, not charged yet",
                                        detail: m.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                            }
                        }
                        ForEach(model.declines) { d in
                            HStack(spacing: Brand.Spacing.xs) {
                                clinicLink(d.clinicId) {
                                    needRow(Brand.Status.canceled, "\(d.displayName)'s card was declined",
                                            detail: declineDetail(d))
                                }
                                Spacer(minLength: 0)
                                // Her word (question 83). Beside the row, not
                                // inside its link, so the tap is only this.
                                if d.paymentId != nil {
                                    answerButton("Resolved", row: d.id, id: "admin.actionNeeded.resolved") { await model.resolve(d) }
                                }
                            }
                        }
                        // A held charge: she looks in Stripe, then answers.
                        // Each answer asks once more, as on the laptop.
                        ForEach(model.held) { h in
                            VStack(alignment: .leading, spacing: 2) {
                                needRow(Brand.Status.responseNeeded, h.displayName,
                                        detail: "\(h.clinicName.map { $0 + ": " } ?? "")Check this charge in Stripe.")
                                HStack(spacing: Brand.Spacing.sm) {
                                    heldAnswer(h, label: "Went through", outcome: "succeeded")
                                    heldAnswer(h, label: "Did not go through", outcome: "canceled")
                                }
                                .padding(.leading, 17)
                            }
                            .accessibilityIdentifier("admin.actionNeeded.held")
                        }
                        // A dispute is answered in Stripe, so the row opens
                        // Stripe's dashboard in Safari, like the toolbar link.
                        ForEach(model.disputes) { d in
                            Link(destination: URL(string: "https://dashboard.stripe.com")!) {
                                needRow(Brand.Status.canceled, "\(d.displayName) disputed a charge",
                                        detail: disputeDetail(d))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("admin.actionNeeded.dispute")
                        }
                        // Decision 0048: a player below a clinic's level
                        // asks once; she answers here.
                        ForEach(model.levelRequests) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                needRow(Brand.Status.responseNeeded,
                                        "\(r.name) (\(r.adultRating.map { LevelGate.number($0) } ?? "no rating")) asks for \(r.label)")
                                HStack(spacing: Brand.Spacing.sm) {
                                    answerButton("Approve", row: r.id, id: "admin.level.approve") { await model.answer(r, approve: true) }
                                    answerButton("Decline", row: r.id, id: "admin.level.decline") { await model.answer(r, approve: false) }
                                }
                                .padding(.leading, 17)
                            }
                            // contain: the row's own id must not cover its
                            // buttons' (it did on the Waitlist row, 2026-10-30).
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("admin.actionNeeded.level")
                        }
                        // Decision 0065: a parent asks for a program that
                        // needs her (Junior Elite, Elite); she answers here.
                        ForEach(model.programRequests) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                needRow(Brand.Status.responseNeeded,
                                        "\(r.childName)\(r.age.map { " (\($0))" } ?? "") asks for \(r.programName)",
                                        detail: r.parentName.map { "Parent: \($0)" })
                                // The parent's note (decision 0066): what she decides from.
                                if let note = r.requestNote, !note.isEmpty {
                                    Text(note)
                                        .brandFont(.subheadline)
                                        .foregroundStyle(Brand.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.leading, 17)
                                        .accessibilityIdentifier("admin.program.note")
                                }
                                HStack(spacing: Brand.Spacing.sm) {
                                    answerButton("Approve", row: r.id, id: "admin.program.approve") { await model.answer(r, approve: true) }
                                    answerButton("Decline", row: r.id, id: "admin.program.decline") { await model.answer(r, approve: false) }
                                }
                                .padding(.leading, 17)
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("admin.actionNeeded.program")
                        }
                        // Decision 0073: a sign-up that waits for her yes or
                        // no. Full never stops her: she is asked first.
                        ForEach(model.signupRequests) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                needRow(Brand.Status.responseNeeded, r.line,
                                        detail: [r.sessionLine, r.parentName.map { "Parent: \($0)" }].compactMap { $0 }.joined(separator: "\n"))
                                HStack(spacing: Brand.Spacing.sm) {
                                    answerButton("Approve", row: r.id, id: "admin.signup.approve") {
                                        if r.isFull { pendingSignupAnswer = PendingSignupAnswer(request: r, approve: true) }
                                        else { await model.answer(r, approve: true) }
                                    }
                                    answerButton("Decline", row: r.id, id: "admin.signup.decline") {
                                        pendingSignupAnswer = PendingSignupAnswer(request: r, approve: false)
                                    }
                                }
                                .padding(.leading, 17)
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("admin.actionNeeded.signup")
                        }
                        // Decision 0063: a parent asks to drop a child in to
                        // one session class; she answers here or on her laptop.
                        ForEach(model.dropinRequests) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                needRow(Brand.Status.responseNeeded, r.line,
                                        detail: r.parentName.map { "Parent: \($0)" })
                                HStack(spacing: Brand.Spacing.sm) {
                                    answerButton("Approve", row: r.id, id: "admin.dropin.approve") { await model.answer(r, approve: true) }
                                    answerButton("Decline", row: r.id, id: "admin.dropin.decline") { await model.answer(r, approve: false) }
                                }
                                .padding(.leading, 17)
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("admin.actionNeeded.dropin")
                        }
                        // A child a pro added who is not in the app. Linking
                        // the child to a family is on her laptop.
                        ForEach(model.walkins) { w in
                            VStack(alignment: .leading, spacing: 2) {
                                needRow(Brand.Status.responseNeeded, w.line, detail: w.parentLine)
                                if let note = w.note, !note.isEmpty {
                                    Text(note)
                                        .brandFont(.subheadline)
                                        .foregroundStyle(Brand.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .padding(.leading, 17)
                                }
                                Text("Not billed yet. Link the child on your laptop.")
                                    .brandFont(.caption)
                                    .foregroundStyle(Brand.textSecondary)
                                    .padding(.leading, 17)
                            }
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier("admin.actionNeeded.walkin")
                        }
                        // Every row opens what it counts (Tara, 2026-10-30:
                        // she tapped "2 in the Player Pool" and nothing
                        // happened). The cancellations and replies open the
                        // list the bell opens; a count that belongs to a
                        // clinic is one row per clinic, opening that clinic.
                        if news > 0 {
                            Button { showNotices = true } label: {
                                needRow(Brand.Status.canceled, news == 1 ? "1 cancellation or reply to see" : "\(news) cancellations or replies to see")
                                    .frame(maxWidth: .infinity, minHeight: Brand.Layout.minTapTarget, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("admin.actionNeeded.notices")
                        }
                        ForEach(perClinic(openOnly: true) { id in model.lateRequests.filter { $0.clinicId == id }.count }, id: \.clinic.id) { row in
                            clinicLink(row.clinic.id, identifier: "admin.actionNeeded.clinic") {
                                needRow(Brand.Status.responseNeeded, "\(row.count) asking to get in after close", detail: clinicDetail(row.clinic))
                            }
                        }
                        ForEach(perClinic(openOnly: true) { model.rosterCounts[$0]?.responseNeeded ?? 0 }, id: \.clinic.id) { row in
                            clinicLink(row.clinic.id, identifier: "admin.actionNeeded.clinic") {
                                needRow(Brand.Status.responseNeeded, "\(row.count) waiting on a reply", detail: clinicDetail(row.clinic))
                            }
                        }
                        ForEach(perClinic(openOnly: true) { model.rosterCounts[$0]?.pool ?? 0 }, id: \.clinic.id) { row in
                            clinicLink(row.clinic.id, identifier: "admin.actionNeeded.clinic") {
                                needRow(Brand.Status.playerPool, "\(row.count) on the Waitlist", detail: clinicDetail(row.clinic))
                            }
                        }
                        if model.zelleAllowed {
                            ForEach(perClinic { model.rosterCounts[$0]?.unpaid ?? 0 }, id: \.clinic.id) { row in
                                clinicLink(row.clinic.id, identifier: "admin.actionNeeded.clinic") {
                                    needRow(Brand.Status.canceled, "\(row.count) unpaid", detail: clinicDetail(row.clinic))
                                }
                            }
                        }
                    }
                    .padding(Brand.Spacing.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                    .overlay(
                        RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline)
                    )
                }
                .accessibilityIdentifier("admin.actionNeeded")
            }
        }
    }

    /// Once the server has answered: the tab behind an alert's page reloads,
    /// even when she closed that page before the answer came back.
    private func answered() {
        if !inTab { NotificationRouter.shared.requestReload() }
    }

    /// An answer on a row, one tap; off while that row's answer is on its way.
    private func answerButton(_ label: String, row: AnyHashable, id: String, _ work: @escaping () async -> Void) -> some View {
        Button {
            Task { await work(); answered() }
        } label: {
            Text(label)
                .brandFont(.chip)
                .foregroundStyle(Brand.navy)
                .frame(minHeight: Brand.Layout.minTapTarget)
                // The whole 44 points take the tap, not just the letters.
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.answering.contains(row))
        .accessibilityIdentifier(id)
    }

    /// One of her two answers on a held charge, confirmed with "Really?".
    private func heldAnswer(_ h: HeldCharge, label: String, outcome: String) -> some View {
        Button {
            pendingHeldAnswer = PendingHeldAnswer(charge: h, label: label, outcome: outcome)
        } label: {
            Text(label)
                .brandFont(.chip)
                .foregroundStyle(Brand.navy)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.answering.contains(h.id))
    }

    private func needRow(_ status: Brand.Status, _ text: String, detail: String? = nil) -> some View {
        HStack(spacing: Brand.Spacing.xs) {
            Circle().fill(status.ink).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(text)
                    .brandFont(.body)
                    .foregroundStyle(Brand.textPrimary)
                if let detail {
                    Text(detail)
                        .brandFont(.caption)
                        .foregroundStyle(Brand.textSecondary)
                }
            }
        }
        // The dot is decoration; the sentence carries the meaning, so the row
        // reads as one element and colour is never the only signal.
        .accessibilityElement(children: .combine)
    }

    /// "Tuesday Ladies 3.0+ on Tue, Sep 29: Insufficient funds (NSF)". No
    /// middle dots (Alex, 2026-10-01: they read as machine-made); the date
    /// already holds a comma, so "on" and a colon carry the joins.
    private func declineDetail(_ d: MoneyDecline) -> String {
        let head = "\(d.clinicName) on \(d.clinicStartsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))"
        guard let reason = DeclineReason.label(d.failureCode) else { return head }
        return "\(head): \(reason)"
    }

    /// "Tuesday Ladies 3.0+ on Tue, Sep 29: $18, respond by Oct 5".
    private func disputeDetail(_ d: MoneyDispute) -> String {
        var line = "\(d.clinicName) on \(d.clinicStartsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())): \(d.amountCents.centsAsPrice)"
        if let by = d.respondBy { line += ", respond by \(by.formatted(.dateTime.month(.abbreviated).day()))" }
        return line
    }

    /// The clinics a count applies to, soonest first, with their count.
    /// `openOnly`: a clinic that is over drops out (Tara, 2026-11-08: "the
    /// action of that completed clinic cleared"). A Waitlist, an unanswered
    /// invitation or a late request means nothing once it has ended; money
    /// still owed does, so the unpaid rows keep every clinic. A canceled
    /// clinic drops out too (Tara, 2026-11-23: an ask for a canceled clinic
    /// was still there the day after).
    private func perClinic(openOnly: Bool = false, _ count: (UUID) -> Int) -> [(clinic: ClinicAdmin, count: Int)] {
        model.clinics.sorted { $0.startsAt < $1.startsAt }
            .filter { !openOnly || !ClinicCompleted.isClosed(endsAt: $0.endsAt, canceled: $0.isCanceled) }
            .map { ($0, count($0.id)) }
            .filter { $0.1 > 0 }
    }

    /// "Coed 105 on Sun, Nov 1, 4:30 PM": which clinic a count row opens.
    private func clinicDetail(_ c: ClinicAdmin) -> String {
        "\(c.name) on \(c.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))"
    }

    /// A money row opens its clinic. A clinic the list does not hold (it
    /// should always) leaves the row as plain text rather than a dead link.
    @ViewBuilder private func clinicLink<Content: View>(_ id: UUID, identifier: String = "admin.actionNeeded.money", @ViewBuilder _ content: () -> Content) -> some View {
        let row = content()
        if let clinic = model.clinics.first(where: { $0.id == id }) {
            NavigationLink {
                AdminClinicDetailView(clinic: clinic, onChanged: { await model.load() })
            } label: {
                row
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
        } else {
            row
        }
    }

    private func section(_ title: String, _ clinics: [ClinicAdmin], empty: String) -> some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(title.uppercased())
                .brandFont(.chip)
                .foregroundStyle(Brand.textSecondary)

            if clinics.isEmpty {
                if !empty.isEmpty {
                    Text(empty)
                        .brandFont(.body)
                        .foregroundStyle(Brand.textSecondary)
                }
            } else {
                ForEach(clinics) { clinic in
                    NavigationLink {
                        AdminClinicDetailView(clinic: clinic, onChanged: { await model.load() })
                    } label: {
                        AdminClinicRow(clinic: clinic, counts: model.rosterCounts[clinic.id])
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("admin.clinic.card")
                }
            }
        }
    }
}

private struct AdminClinicRow: View {
    let clinic: ClinicAdmin
    let counts: RosterCounts?

    var body: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
            HStack {
                Text(clinic.name)
                    .brandFont(.headline)
                    .foregroundStyle(Brand.navy)
                Spacer()
                if clinic.isPrivate == true { PrivateChip() }
                if clinic.isCanceled {
                    StatusChip(.canceled)
                } else if clinic.isDraft {
                    Text("Draft")
                        .brandFont(.chip)
                        .foregroundStyle(Brand.textSecondary)
                } else if completed {
                    // Tara, 2026-11-08: "Would be nice to have 'completed'
                    // next to clinics that have been completed".
                    Text("Completed")
                        .brandFont(.chip)
                        .foregroundStyle(Brand.textSecondary)
                        .accessibilityIdentifier("admin.clinic.completed")
                }
            }

            Text(timeLine)
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textSecondary)

            // Admin-only counts. Never render this on a player screen. A
            // canceled clinic has nothing to count; the chip is the message.
            if let c = counts, !clinic.isCanceled {
                HStack(spacing: Brand.Spacing.sm) {
                    CountPill(status: .youreIn, count: c.taken, capacity: clinic.internalCapacity)
                    // Over: who came is the story; a Waitlist is not.
                    if c.pool > 0 && !completed { CountPill(status: .playerPool, count: c.pool) }
                    if c.responseNeeded > 0 && !completed { CountPill(status: .responseNeeded, count: c.responseNeeded) }
                }
                .padding(.top, 2)
            }
        }
        .padding(Brand.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
        .contentShape(Rectangle())
    }

    private var completed: Bool {
        ClinicCompleted.isCompleted(endsAt: clinic.endsAt, canceled: clinic.isCanceled)
    }

    private var timeLine: String {
        clinic.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        + " at "
        + clinic.startsAt.formatted(.dateTime.hour().minute())
    }
}

/// "You're In! 11/12" on her clinic card and clinic page. Admin only.
struct CountPill: View {
    let status: Brand.Status
    let count: Int
    var capacity: Int? = nil

    var body: some View {
        Text(capacity.map { "\(status.label) \(count)/\($0)" } ?? "\(status.label) \(count)")
            .brandFont(.chip)
            .foregroundStyle(status.ink)
            .padding(.horizontal, Brand.Spacing.xs)
            .padding(.vertical, 3)
            .background(Capsule().fill(status.tint))
            .accessibilityLabel("\(status.label): \(count)\(capacity.map { " of \($0)" } ?? "")")
    }
}

/// "Private" on Tara's clinic card and clinic page (decision 0062): the
/// clinic is listed only to who she invites or adds. Icon and word, never
/// colour alone.
struct PrivateChip: View {
    var body: some View {
        Label("Private", systemImage: "lock.fill")
            .brandFont(.chip)
            .foregroundStyle(Brand.textPrimary)
            .padding(.horizontal, Brand.Spacing.xs)
            .padding(.vertical, 3)
            .background(Capsule().fill(Brand.surfaceWarm))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("admin.clinic.private")
    }
}

/// Which ended clinics Tara's Past section shows: those that ended in the
/// last 7 days. Pure, so `PastWeekTests` can pin the edges.
enum PastWeek {
    static func contains(endsAt: Date, now: Date = .now) -> Bool {
        endsAt < now && endsAt >= now.addingTimeInterval(-7 * 24 * 3600)
    }
}

/// A clinic is Completed once it has ended, unless it was canceled (the
/// Canceled chip says that). Pure, so `PastWeekTests` can pin the edges.
enum ClinicCompleted {
    static func isCompleted(endsAt: Date, canceled: Bool, now: Date = .now) -> Bool {
        !canceled && endsAt < now
    }

    /// Nothing about it is left to answer: it has ended, or it was canceled.
    static func isClosed(endsAt: Date, canceled: Bool, now: Date = .now) -> Bool {
        canceled || endsAt < now
    }
}
