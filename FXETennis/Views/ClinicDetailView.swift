//
//  ClinicDetailView.swift
//  FXETennis
//
//  One clinic, full detail, and the single primary action for the player's
//  current state. The action shown is driven entirely by their registration
//  status, per the Developer Guide's "one appropriate primary action" rule:
//    not registered + open   -> Register
//    You're In!              -> Cancel Registration
//    Waitlist                -> Leave Waitlist
//    Response Needed         -> Accept / Decline
//    not open yet            -> "Registration opens ..."
//    closed, not started     -> Message Tara (the late request)
//    started, not registered -> no action (review, 2026-09-27: Register
//                               stayed, and a tap met registration_closed)
//    canceled clinic         -> Canceled banner, no action
//    not known yet           -> a spinner, or Try again after a failed load
//    no longer listed        -> no action
//  The not-registered rows are ClinicPublic.door(isMember:now:), unit-tested.
//
//  Beside the one action (2026-09-28): "Add to Calendar" under You're In!
//  before the start (ClinicCalendarEvent: name and times only, hard rule 1),
//  and "Remind me" / "Reminder set" under "Registration opens ..." (a
//  notification on this phone at this player's opening, RegistrationReminder).
//  A success haptic when Register, Accept or Decline lands, a warning when
//  one is refused, and the status chip changes over 0.35 s (StatusChipMotion).
//
//  Still hides everything players must not see: no capacity, no counts, no other
//  players, no court, no location. Only this player's own status.
//

import SwiftUI
import StoreKit
import Supabase

@MainActor
@Observable
final class ClinicDetailModel {
    var registration: MyRegistration?
    var messages: [ClinicMessage] = []
    var working = false
    var notice: String?      // friendly "someone got there first" / error text
    /// A load has worked. Until then the page tries again when it comes back.
    var loaded = false
    /// The server has said whether this player is in this clinic, or the list
    /// that opened the page knew a spot. Until then nil means "not asked yet",
    /// and Register would be a claim the page cannot make.
    var knowsRegistration: Bool
    /// The server no longer lists this clinic for this player (canceled before
    /// they joined, made private): nothing to do here any more.
    var gone = false
    /// The last load failed; the action area offers Try again.
    var loadFailed = false
    /// Set once the player has asked Tara to fit them in after registration
    /// closed. Kept on the model rather than derived from the server so the
    /// screen changes the instant she is messaged; `late_requests` has a unique
    /// index on (clinic, player) while pending, so a double tap is refused
    /// server-side regardless.
    var lateRequestSent = false
    /// The clinic as the server has it now. The page is opened with the copy
    /// the list had; a pull or coming back to the app used to reload only the
    /// registration, so a canceled clinic kept its Register button and a moved
    /// start kept the old cutoff (audit 2026-10-12).
    var freshClinic: ClinicPublic?
    /// This player's level requests and approvals (decision 0048); nil until
    /// a read has worked.
    var levelApprovals: [LevelApproval]?
    /// Remembered from the page's first load, so a reload after an action
    /// (which knows only the clinic) still reads the approvals.
    private var playerId: UUID?
    /// A pro reads every message their clinics' players got, not only their own.
    var isPro = false
    /// Loads are numbered, and an answer older than the one on screen is
    /// dropped: a push landing mid-load can overlap two.
    private var asked = 0
    private var shown = 0
    /// What the last failed load said, while it is what `notice` says.
    private var loadLine: String?
    private let reads: Reads

    /// The page's reads, so a test can answer them without a network.
    struct Reads {
        var registrations: () async throws -> [MyRegistration] = { try await RegistrationRepository.mine() }
        var clinic: (UUID) async throws -> ClinicPublic? = { try await ClinicRepository.clinic(id: $0) }
        var approvals: (UUID) async throws -> [LevelApproval] = { try await LevelRepository.mine(playerId: $0) }
        var messages: (UUID) async throws -> [ClinicMessage] = { try await ClinicRepository.messages(clinicId: $0) }
        var proMessages: (UUID) async throws -> [ClinicMessage] = { try await ProRepository.messages(clinic: $0) }
    }

    init(registration: MyRegistration? = nil, reads: Reads = Reads()) {
        self.registration = registration
        knowsRegistration = registration != nil
        self.reads = reads
    }

    /// Ask Tara to fit this player in after registration has closed.
    ///
    /// Not a registration: `request_late_spot` creates a request she approves or
    /// declines, because hard rule 2 says only she puts anyone in a clinic.
    func requestLateSpot(clinicId: UUID, playerId: UUID) async throws {
        do {
            _ = try await RegistrationRepository.requestLateSpot(
                clinicId: clinicId, playerId: playerId, message: nil)
        } catch {
            // Asked already (the page was left and opened again): the one
            // pending request per clinic is a unique index, so this is the
            // answer that says Tara has it, not a race (audit 2026-10-12).
            guard Self.isAlreadyAsked(error) else { throw error }
        }
        lateRequestSent = true
    }

    nonisolated static func isAlreadyAsked(_ error: Error) -> Bool {
        let text = String(describing: error)
        return text.contains("23505") || text.contains("duplicate key")
    }

    /// `keepingNotice`: a reload nobody on this page asked for (a push, an
    /// answer from a notification) leaves the line on screen alone, unless it
    /// only said that a load had failed.
    func load(clinicId: UUID, playerId: UUID? = nil, keepingNotice: Bool = false) async {
        asked += 1
        let request = asked
        if let playerId { self.playerId = playerId }
        loadFailed = false
        do {
            let regs = try await reads.registrations()
            // Leniently: no answer keeps the copy the page opened with. An
            // answer with no clinic in it is not that: it is gone.
            let current: Result<ClinicPublic?, Error>
            do { current = .success(try await reads.clinic(clinicId)) } catch { current = .failure(error) }
            // Leniently too: a failed read keeps what was known, and with
            // nothing known gates nothing. Read before anything is drawn, so
            // Register and Request Approval never swap under a finger.
            var levels: [LevelApproval]?
            if let id = self.playerId { levels = try? await reads.approvals(id) }
            guard request >= shown else { return }
            shown = request
            if let levels { levelApprovals = levels }
            registration = regs.first { $0.clinicId == clinicId && $0.status != .canceled }
            knowsRegistration = true
            if case .success(let clinic) = current {
                if let clinic { freshClinic = clinic }
                gone = clinic == nil
            }
            let mine = try await reads.messages(clinicId)
            guard request >= shown else { return }
            if isPro {
                // Their own first: the other read failing takes nothing away.
                messages = ClinicMessage.together(mine, messages)
                let all = try await reads.proMessages(clinicId)
                guard request >= shown else { return }
                messages = ClinicMessage.together(mine, all)
            } else {
                messages = mine
            }
            // A load that worked clears an old "Couldn't reach the server"
            // (review, 2026-09-27: it stayed after a pull that succeeded).
            // `act` sets its own notice after this, so a refusal still shows.
            if !keepingNotice || notice == loadLine { notice = nil }
            loadLine = nil
            loaded = true
        } catch {
            guard request >= shown else { return }
            let failure = RequestFailure(error)
            if failure != .cancelled {
                loadFailed = true
                notice = failure.line ?? "Couldn't load this clinic."
                loadLine = notice
            }
        }
    }

    /// What a failed action tells the player, and which onboarding step the
    /// server's refusal should reopen.
    struct FailureOutcome: Equatable {
        let notice: String?
        let reopens: SessionStore.Gate?
    }

    /// The refusals this screen can explain, then what the request met. Only
    /// a real answer from the server is read as a race: a timeout or no signal
    /// used to read "someone beat you to the punch", so she did not retry and
    /// lost her place (MVP audit item 9).
    nonisolated static func outcome(for error: Error) -> FailureOutcome {
        let text = String(describing: error)
        // A card on file is required to register once payments are on
        // (decision 0012). The card step reopens with fresh switches.
        if text.says("card_required") {
            return FailureOutcome(notice: "Add a card on your Profile to register.", reopens: .card)
        }
        // Decision 0024, Tara's question 78: a card whose last charge was
        // declined holds no spot, and "App needs to tell them why their card
        // isn't working". Stripe's code rides in the refusal's hint
        // (20260928700001), in her approved words (CardDecline). The card
        // step opens so a new card can be saved. Not a race.
        if text.says("card_declined") {
            return FailureOutcome(notice: CardDecline.line((error as? PostgrestError)?.hint),
                                  reopens: .cardDeclined)
        }
        // A new waiver version, or Not now earlier: the waiver opens over
        // this page (decision 0013 §4), and the words stay under it.
        if text.says("waiver_required") || text.says("junior_waiver_required") {
            return FailureOutcome(notice: "Sign the waiver first.", reopens: .waiver)
        }
        // Decision 0015 §13. Placeholder words until Tara writes them
        // (question 63); without this line a blocked non-member was
        // told someone beat them to the punch, which is not what happened.
        if text.says("back_to_back_105") {
            return FailureOutcome(notice: "Non-members can take one 105 a day until 48 hours before.", reopens: nil)
        }
        // A canceled clinic has no spots (20260928300001) and a finished one
        // cannot be joined (20260928400001). Nobody beat anyone to it, so not
        // the race line: the page's own approved words for each.
        if text.says("clinic_canceled") {
            return FailureOutcome(notice: "This clinic has been canceled.", reopens: nil)
        }
        if text.says("clinic_ended") || text.says("registration_closed") {
            return FailureOutcome(notice: "Registration has closed for this clinic.", reopens: nil)
        }
        // A double tap, or the same player on two phones: she is already in,
        // and the reload shows it. "Someone beat you" beside her own
        // You're In! chip read as losing (review, 2026-10-04).
        if text.says("already_registered") {
            return FailureOutcome(notice: nil, reopens: nil)
        }
        // Refusals that are not races, in words that say what happened
        // (audit 2026-10-12: each read "someone beat you to the punch").
        if text.says("registration_not_open") {
            return FailureOutcome(notice: "Registration isn't open yet.", reopens: nil)
        }
        if text.says("clinic_full") {
            return FailureOutcome(notice: "That clinic is full now.", reopens: nil)
        }
        if text.says("clinic_already_started") {
            return FailureOutcome(notice: "Registration has closed for this clinic.", reopens: nil)
        }
        // Decision 0048: below the clinic's level with no approval, met on a
        // page loaded before Tara removed one. The reload shows her button.
        if text.says("level_approval_required") {
            return FailureOutcome(notice: "Ask \(Club.coach) for approval first.", reopens: nil)
        }
        // Asked when no longer needed: Tara approved meanwhile, or the
        // rating changed. The reload shows Register.
        if text.says("approval_not_needed") {
            return FailureOutcome(notice: "That just changed. Here's the latest.", reopens: nil)
        }
        // The clinic is not theirs to join any more (decision 0044, or Tara
        // canceled it: the reload drops the button), or a second cancel or
        // Leave met a spot already gone. Nobody took a seat from anyone.
        if ["clinic_not_found", "audience_mismatch", "already_canceled", "not_in_pool"].contains(where: text.says) {
            return FailureOutcome(notice: "That just changed. Here's the latest.", reopens: nil)
        }
        // The note could not be saved: the clinic started, or the spot is
        // gone (decision 0039). Not a race for a seat.
        if text.says("note_not_editable") || text.says("note_too_long") {
            return FailureOutcome(notice: "Couldn't save your note.", reopens: nil)
        }
        let failure = RequestFailure(error)
        switch failure {
        case .unreachable, .rateLimited:
            return FailureOutcome(notice: failure.line, reopens: nil)
        case .cancelled:
            return FailureOutcome(notice: nil, reopens: nil)
        case .other:
            // The server answered and refused: every other refusal is a race,
            // and the reload shows the real state.
            return FailureOutcome(notice: "Sorry, someone beat you to the punch. Here's the latest!", reopens: nil)
        }
    }

    /// The haptic after an action (2026-09-28). A success when Register,
    /// Accept or Decline has landed the player in You're In! or on the
    /// Waitlist, read from the status the reload shows, not from the tap. A
    /// warning when one of those was refused or could not reach the server.
    /// Nothing for cancelling, leaving the Waitlist, the late request, or a
    /// screen that went away. Unit-tested (PlayerFeelTests).
    enum Haptic: Equatable { case success, warning }

    nonisolated static func haptic(landing: Bool, landedIn status: RegistrationStatus?,
                                   failure: FailureOutcome?) -> Haptic? {
        guard landing else { return nil }
        if let failure { return failure.notice == nil ? nil : .warning }
        return status == .in_ || status == .pool ? .success : nil
    }

    /// Each moves once per haptic; the page plays one on every change.
    var successes = 0
    var warnings = 0
    /// Moves when this landing should show Apple's rating popup (ReviewPrompt).
    var askForReview = 0

    private func feel(_ haptic: Haptic?) {
        switch haptic {
        case .success?: successes &+= 1
        case .warning?: warnings &+= 1
        case nil: break
        }
    }

    /// Runs an action, surfaces a friendly notice on failure, and reloads so the
    /// button reflects the new truth. Every transition is conditional server-side
    /// (hard rule 3); a race just means the reload shows the real state.
    /// `landing`: Register, Accept or Decline, whose result is a place in
    /// You're In! or on the Waitlist (the haptic above). Returns what went
    /// wrong, or nil.
    @discardableResult
    func act(clinicId: UUID, landing: Bool = false, _ work: @escaping () async throws -> Void,
             onChanged: () async -> Void,
             reopen: (SessionStore.Gate) async -> Void = { _ in }) async -> FailureOutcome? {
        working = true; notice = nil
        defer { working = false }
        do {
            try await work()
            await load(clinicId: clinicId)
            feel(Self.haptic(landing: landing, landedIn: registration?.status, failure: nil))
            // A happy moment: Register or Accept that landed in You're In!.
            if landing, registration?.status == .in_, ReviewPrompt.recordYoureIn() { askForReview &+= 1 }
            await onChanged()
            return nil
        } catch {
            await load(clinicId: clinicId)
            let outcome = Self.outcome(for: error)
            notice = outcome.notice
            loadLine = nil
            feel(Self.haptic(landing: landing, landedIn: registration?.status, failure: outcome))
            if let gate = outcome.reopens { await reopen(gate) }
            return outcome
        }
    }
}

/// A destructive action waiting for the player to confirm it.
///
/// Exists because all three irreversible taps used to fire instantly: one
/// mistap standing courtside and you were out of the clinic, with re-registering
/// possibly landing you at the BACK of the Waitlist. The spec's own rule is
/// that destructive actions confirm first. Identifiable so a single
/// confirmationDialog serves every destructive button on the screen.
private struct PendingAction: Identifiable {
    let id = UUID()
    let title: String       // what the button said, repeated as the question
    let confirmLabel: String// distinct from the button label, so a UI test (and
                            // a person) can tell the two apart at a glance
    let work: () async throws -> Void
}

struct ClinicDetailView: View {
    @State private var pending: PendingAction?
    /// Inside the cutoff the cancel needs the player's note first (0010).
    @State private var lateCancel: MyRegistration?
    @State private var cutoffHours = 3
    /// Apple's New Event editor is up ("Add to Calendar").
    @State private var addingToCalendar = false
    /// A "Remind me" is waiting for this clinic, as the notification center says.
    @State private var reminderSet = false
    @State private var reminderBusy = false
    /// The note for Tara as typed (decision 0039): sent with Register, or
    /// saved on its own once she holds a spot.
    @State private var noteDraft = ""
    @FocusState private var noteFocused: Bool
    /// The copy the page was opened with; `clinic` is the fresher one once loaded.
    private let initialClinic: ClinicPublic
    private var clinic: ClinicPublic { model.freshClinic ?? initialClinic }
    /// Decision 0048: whether this player must ask Tara before this clinic.
    private var levelGate: LevelGate.State {
        LevelGate.state(rating: session.activePlayer?.adultRating,
                        minRating: clinic.minRating, approvals: model.levelApprovals)
    }
    let isMember: Bool
    var onChanged: () async -> Void = {}

    /// `registration`: the spot the list already knew, so the page opens on it.
    init(clinic: ClinicPublic, isMember: Bool, registration: MyRegistration? = nil,
         onChanged: @escaping () async -> Void = {}) {
        self.initialClinic = clinic
        _model = State(initialValue: ClinicDetailModel(registration: registration))
        self.isMember = isMember
        self.onChanged = onChanged
    }

    @Environment(SessionStore.self) private var session
    /// Accept and Decline stack at the accessibility text sizes.
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openURL) private var openURL
    @State private var model: ClinicDetailModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                header
                if clinic.isCanceled { canceledBanner }
                detailCard
                messageBoard
                if let notice = model.notice { noticeText(notice) }
                // Redrawn at this viewer's opening, the close and the start,
                // so Register appears at 8:00 on the second and gives way to
                // the late-request door at the close, with nobody pulling to
                // refresh (MVP audit item 8). The clock is read at each draw.
                TimelineView(.explicit(RedrawSchedule.at(clinic.upcomingMoments(isMember: isMember)
                                                          + clinic.lateCancelMoment(cutoffHours: cutoffHours)))) { _ in
                    let now = Date()
                    VStack(spacing: Brand.Spacing.sm) {
                        // Register, the note, Message Tara and Remind me all need a
                        // player. Tara and the pros have none, and Register used to
                        // do nothing at all when they tapped it (audit 2026-10-12):
                        // the server needs a player to register, so the controls are
                        // simply not offered to an account without one.
                        if hasPlayer, model.knowsRegistration, !model.gone, model.registration != nil || levelGate == .open, ClinicNote.offered(status: model.registration?.status,
                                              door: clinic.door(isMember: isMember, now: now),
                                              isCanceled: clinic.isCanceled,
                                              startsAt: clinic.startsAt, now: now) {
                            noteArea
                        }
                        confirmDialog(actionArea(now: now))
                        // Under the action and outside its confirmation, so
                        // the cancel dialog stays anchored to the cancel
                        // button alone. Gone at the start (this redraws then).
                        if ClinicCalendarEvent.offered(status: model.registration?.status, clinic: clinic, now: now) {
                            addToCalendarButton
                        }
                    }
                }
            }
            .padding(Brand.Spacing.pageMargin)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(CourtBackdrop())
        .crispTopEdge()
        .navigationTitle(clinic.name)
        .navyBanner()
        .navigationBarTitleDisplayMode(.inline)
        // The page opens with the name as its own serif heading; drawn in
        // the bar too, it read twice (2026-09-28). Kept for VoiceOver.
        .hidesBarTitle()
        .task {
            model.isPro = session.account?.isPro == true
            if !model.loaded { await model.load(clinicId: clinic.id, playerId: session.activePlayer?.id) }
            await syncReminder()
        }
        // The saved note fills the box whenever the server's copy changes
        // (a load, a save), never while she is mid-sentence otherwise.
        .onChange(of: model.registration?.playerNote, initial: true) { _, saved in
            if model.registration != nil { noteDraft = saved ?? "" }
        }
        .task {
            if let hours = try? await RegistrationRepository.cancelCutoffHours() { cutoffHours = hours }   // quiet: read again before any cancel (CancelPolicy.cancel)
        }
        .sheet(isPresented: $addingToCalendar) {
            AddToCalendarSheet(clinic: clinic) { addingToCalendar = false }
                .ignoresSafeArea()
        }
        // Played once the reload shows where the player landed (or why not).
        .sensoryFeedback(.success, trigger: model.successes)
        .sensoryFeedback(.warning, trigger: model.warnings)
        // Apple's rating popup, a moment after the You're In! chip has shown
        // (ReviewPrompt). Never during UI tests: a development build shows it
        // every time and it would sit over the next tap.
        .onChange(of: model.askForReview) {
            guard !AppEnv.isUITesting else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                requestReview()
            }
        }
        .sheet(item: $lateCancel) { reg in
            LateCancelSheet(cutoffHours: cutoffHours) { note in
                let failure = await run {
                    try await RegistrationRepository.cancelRegistration(registrationId: reg.id, note: note)
                }
                // Still in: the sheet stays, saying why, with the note in it.
                return model.registration?.status == .in_ ? failure?.notice : nil
            }
        }
        .refreshable { await model.load(clinicId: clinic.id, playerId: session.activePlayer?.id); await syncReminder() }
        // A Waitlist player who left this page open sees Response Needed when she
        // comes back to the app, not the state from before (MVP audit item 8).
        .reloadOnForeground { await model.load(clinicId: clinic.id, playerId: session.activePlayer?.id); await syncReminder() }
        // An answer from the invitation's own buttons, or a push landing,
        // while this page is open (NotificationRouter).
        // A refusal line on screen stays: an unrelated push landing a moment
        // later must not wipe "Sign the waiver first." (review, 2026-09-28).
        // Signed, or a card saved: the line that asked for it is out of date.
        .onChange(of: session.stepsPassed) { old, new in if new > old { model.notice = nil } }
        .onChange(of: NotificationRouter.shared.reloads) {
            Task { await model.load(clinicId: clinic.id, playerId: session.activePlayer?.id, keepingNotice: true); await syncReminder() }
        }
    }

    /// Every action on this screen goes through here, so a refusal for the
    /// waiver or the card reopens that step (SessionStore.reopen).
    @discardableResult
    private func run(landing: Bool = false, _ work: @escaping () async throws -> Void) async -> ClinicDetailModel.FailureOutcome? {
        let failure = await model.act(clinicId: clinic.id, landing: landing, work, onChanged: onChanged,
                                      reopen: { gate in await session.reopen(gate) })
        await syncReminder()
        return failure
    }

    /// The waiting reminder for this clinic. The page drops it once she
    /// holds a spot (its registration is reloaded, so that is fresh) and
    /// reads whether one is waiting. It never moves one: its copy of the
    /// clinic is as old as the page, so moves and the other drops come from
    /// Home and the Clinics tab, which load the clinic anew (review,
    /// 2026-09-28). And the permission, so the button goes when
    /// notifications were turned off in Settings meanwhile.
    private func syncReminder() async {
        await PushRegistrar.shared.refreshStatus()
        if model.registration != nil { RegistrationReminders.cancel(for: clinic.id) }
        reminderSet = await RegistrationReminders.isSet(for: clinic.id)
    }

    // MARK: header

    private var header: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(clinic.name)
                .brandFont(.display)
                .foregroundStyle(Brand.navy)
                .accessibilityIdentifier("clinic.title")
            // Canceled by Tara outranks the spot she held (audit 2026-10-12).
            if clinic.isCanceled {
                StatusChip(.canceled)
                    .accessibilityIdentifier("clinic.statusChip")
            } else if let status = model.registration?.status.display {
                StatusChip(status)
                    .statusChipMotion()
                    .accessibilityIdentifier("clinic.statusChip")
            }
        }
        .animatesStatusChip(model.registration?.status)
    }

    private var canceledBanner: some View {
        Text("This clinic has been canceled.")
            .brandFont(.bodyEmphasis)
            .foregroundStyle(Brand.Status.canceled.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Brand.Spacing.md)
            .background(Brand.Status.canceled.tint, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
    }

    // MARK: detail

    private var detailCard: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
            detailRow("calendar", clinic.startsAt.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            detailRow("clock", timeRange)
            if let price = clinic.priceCents(forMember: isMember) {
                detailRow("tennisball", "\(durationLine), \(price.centsAsPrice)")
            }
            if let desc = clinic.description, !desc.isEmpty {
                Divider().overlay(Brand.hairline)
                Text(desc)
                    .brandFont(.body)
                    .foregroundStyle(Brand.textPrimary)
            }
        }
        .padding(Brand.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
    }

    private func detailRow(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .brandFont(.subheadline)
            .foregroundStyle(Brand.textSecondary)
    }

    // MARK: message board

    @ViewBuilder private var messageBoard: some View {
        if !model.messages.isEmpty {
            VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
                Text("FROM \(Club.coach.uppercased())").brandFont(.caption).foregroundStyle(Brand.textSecondary)
                ForEach(model.messages) { msg in
                    ClinicMessageCard(message: msg) {
                        // An email to Tara quoting her message (ReplyToTara).
                        // Players only: Tara and the pros have no player here.
                        if hasPlayer, let reply = ReplyToTara.url(replyingTo: msg.body, clinic: clinic.name) {
                            Button("Reply to \(Club.coach)") { openURL(reply) }
                                .brandFont(.subheadline)
                                .foregroundStyle(Brand.navy)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                                .accessibilityIdentifier("clinic.message.reply")
                        }
                    }
                }
            }
        }
    }

    private func noticeText(_ text: String) -> some View {
        Text(text)
            .brandFont(.caption)
            .foregroundStyle(Brand.Status.playerPool.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: the one primary action

    /// One dialog for every destructive button. `item:` binding means the
    /// dialog always describes the action that summoned it.
    private func confirmDialog<V: View>(_ v: V) -> some View {
        v.confirmationDialog(
            pending?.title ?? "",
            isPresented: .init(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible
        ) {
            if let p = pending {
                Button(p.confirmLabel, role: .destructive) {
                    Task { await run(p.work) }
                }
                Button("Keep my spot", role: .cancel) {}
            }
        }
    }

    /// Whether this account can register at all: Tara and the pros have no
    /// player profile (Session.skipsPlayerSteps), so nothing here applies.
    private var hasPlayer: Bool { session.activePlayer != nil }

    @ViewBuilder private func actionArea(now: Date) -> some View {
        if clinic.isCanceled || !hasPlayer || model.gone {
            EmptyView()
        } else if !model.knowsRegistration {
            if model.loadFailed {
                Button {
                    Task { await model.load(clinicId: clinic.id, playerId: session.activePlayer?.id) }
                } label: {
                    Text("Try again").modifier(QuietButtonLabel(stroke: Brand.hairline))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("clinic.retry")
            } else {
                ProgressView()
                    .tint(Brand.navy)
                    .frame(maxWidth: .infinity, minHeight: Brand.Layout.comfortableTapTarget)
            }
        } else if let reg = model.registration {
            switch reg.status {
            // Once the clinic has started there is nothing to cancel: a tap
            // mid-clinic was recorded as a late cancel and moved her off the
            // roster she was standing on (audit 2026-10-12). The page redraws
            // at the start (upcomingMoments), so the button goes on the second.
            case .in_ where now >= clinic.startsAt:
                EmptyView()
            case .in_:
                if CancelPolicy.isInsideCutoff(startsAt: clinic.startsAt, cutoffHours: cutoffHours, now: now) {
                    // Same button, different path: the fee applies now, so
                    // her sentence and the note come before the cancel.
                    Button(role: .destructive) { lateCancel = reg } label: {
                        actionLabel("Cancel Registration", fg: Brand.Status.canceled.ink, bg: Brand.surfaceRaised)
                            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
                    }
                    .disabled(model.working)
                } else {
                    destructiveButton("Cancel Registration", confirm: "Yes, cancel my spot") {
                        // Late by now means the late sheet, never a silent fee.
                        try await CancelPolicy.cancel(startsAt: clinic.startsAt, hours: RegistrationRepository.cancelCutoffHours) {
                            cutoffHours = $0
                            lateCancel = reg
                        } cancel: {
                            try await RegistrationRepository.cancelRegistration(registrationId: reg.id)
                        }
                    }
                }
            case .pool:
                if let line = reg.waitlistLine {
                    // Decision 0064: her own place, never the Waitlist's length.
                    Text(line)
                        .brandFont(.bodyEmphasis)
                        .foregroundStyle(Brand.navy)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("clinic.waitlistPosition")
                }
                destructiveButton("Leave Waitlist", confirm: "Yes, leave the waitlist") {
                    try await RegistrationRepository.leavePool(registrationId: reg.id)
                }
            case .responseNeeded:
                // Side by side, or stacked at the accessibility text sizes,
                // where half the width cannot hold "Decline".
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: Brand.Spacing.sm))
                    : AnyLayout(HStackLayout(spacing: Brand.Spacing.sm))
                layout {
                    primaryButton("Accept", landing: true) {
                        try await RegistrationRepository.respondToInvitation(registrationId: reg.id, accept: true)
                    }
                    secondaryButton("Decline", landing: true) {
                        try await RegistrationRepository.respondToInvitation(registrationId: reg.id, accept: false)
                    }
                }
            case .canceled, .unknown:
                EmptyView()
            }
        } else {
            notRegisteredArea(clinic.door(isMember: isMember, now: now))
        }
    }

    /// Someone with no registration here. Which door is ClinicPublic.door:
    /// before the opening, when it opens; then Register; from the close, the
    /// late request; from the start, nothing, because a clinic Tara is
    /// already coaching has nothing left to sign up for.
    @ViewBuilder private func notRegisteredArea(_ door: RegistrationDoor) -> some View {
        let gate = levelGate
        if gate != .open, door == .register || door == .askTara {
            // Decision 0048: below the clinic's level, Tara's request takes
            // the place of Register and of the late-request door, both of
            // which the server would refuse.
            levelApprovalArea(asked: gate == .asked)
        } else {
            doorArea(door)
        }
    }

    /// Tara's words (email of 2026-10-15): her sentence and her button; then
    /// our one line once asked. Asking registers for nothing.
    @ViewBuilder private func levelApprovalArea(asked: Bool) -> some View {
        let level = clinic.minRating ?? 0
        let label = LevelGate.label(level: level, gender: session.activePlayer?.gender)
        VStack(spacing: Brand.Spacing.sm) {
            if asked {
                HStack(spacing: Brand.Spacing.xs) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Brand.Status.youreIn.ink)
                    Text("Request sent. \(Club.coach) will let you know.")
                        .brandFont(.bodyEmphasis)
                        .foregroundStyle(Brand.textPrimary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("clinic.levelRequested")
            } else {
                Text(LevelGate.prompt(rating: session.activePlayer?.adultRating ?? 0, label: label))
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                primaryButton(LevelGate.buttonTitle(label: label)) {
                    guard let playerId = session.activePlayer?.id else { return }
                    try await LevelRepository.request(playerId: playerId, level: level)
                }
                .accessibilityIdentifier("clinic.requestLevelApproval")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Brand.Spacing.xs)
    }

    @ViewBuilder private func doorArea(_ door: RegistrationDoor) -> some View {
        switch door {
        case .askTara:
            // Registration has closed. Before 2026-08-27 this branch did not
            // exist: `closesAt` was decoded on ClinicPublic and read by NO view,
            // so the Register button stayed fully enabled on a closed clinic and
            // tapping it failed with a raw `registration_closed` from Postgres.
            // The server was right and the screen lied.
            //
            // Tara's answer covers this exact moment: "if they try to register
            // within 3 hours, they have the option to send me a direct message
            // to get into the clinic, assuming there is space and it isn't
            // full." So the closed state is not a dead end, it is a door.
            lateRequestArea
        case .register:
            primaryButton("Register", landing: true) {
                guard let playerId = session.activePlayer?.id else { return }
                _ = try await RegistrationRepository.register(clinicId: clinic.id, playerId: playerId,
                                                              note: ClinicNote.cleaned(noteDraft))
            }
        case .opens(let openMoment):
            VStack(spacing: Brand.Spacing.xs) {
                Text("Registration opens \(openMoment.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))")
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(Brand.Spacing.md)
                // Not while notifications are off: Home already says so.
                if RegistrationReminder.offersButton(status: PushRegistrar.shared.status) {
                    reminderButton
                }
            }
        case .none:
            EmptyView()
        }
    }

    /// The closed-window state: explain why, then offer the way through.
    ///
    /// Copy note: every sentence here is functional rather than promotional, and
    /// the ask is phrased as messaging Tara because that is exactly how she
    /// described it. It is chrome under hard rule 13, but it is chrome about a
    /// disappointment, so it says what happened and what can be done rather than
    /// apologising.
    @ViewBuilder private var lateRequestArea: some View {
        VStack(spacing: Brand.Spacing.sm) {
            if model.lateRequestSent {
                HStack(spacing: Brand.Spacing.xs) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Brand.Status.youreIn.ink)
                    Text("\(Club.coach) has your message.")
                        .brandFont(.bodyEmphasis)
                        .foregroundStyle(Brand.textPrimary)
                }
                Text("She will let you know as soon as possible if there is room in this clinic")
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .multilineTextAlignment(.center)
            } else {
                Text("Registration has closed for this clinic.")
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(Brand.textPrimary)
                Text("You can still ask \(Club.coach) to fit you in.")
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .multilineTextAlignment(.center)

                primaryButton("Message \(Club.coach)") {
                    guard let playerId = session.activePlayer?.id else { return }
                    try await model.requestLateSpot(clinicId: clinic.id, playerId: playerId)
                }
                .accessibilityIdentifier("clinic.lateRequest")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Brand.Spacing.xs)
    }

    // MARK: the note for Tara

    /// Tara, 2026-10-11: a private note at Register, "Only Tara sees this",
    /// her example inside the box. The label is the late-cancel sheet's
    /// approved one. Once she holds a spot, Save appears when the box
    /// differs from what Tara has.
    private var noteArea: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text("Note for \(Club.coach) (optional)")
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textPrimary)
            TextField("please put me on court with my friend Jane", text: $noteDraft, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Note for \(Club.coach) (optional)")
                .accessibilityIdentifier("clinic.note")
                .focused($noteFocused)
                // Return is Done: the keyboard goes, so Register under the
                // box is in reach. A note is one thought, not paragraphs.
                .submitLabel(.done)
                .onChange(of: noteDraft) { _, typed in
                    let (fitted, finished) = ClinicNote.edited(typed)
                    if fitted != typed { noteDraft = fitted }
                    if finished { noteFocused = false }
                }
            Text("Only \(Club.coach) sees this")
                .brandFont(.caption)
                .foregroundStyle(Brand.textSecondary)
                .accessibilityIdentifier("clinic.noteCaption")
            if let reg = model.registration,
               ClinicNote.cleaned(noteDraft) != ClinicNote.cleaned(reg.playerNote ?? "") {
                Button {
                    Task {
                        await run {
                            try await RegistrationRepository.setNote(registrationId: reg.id,
                                                                     note: ClinicNote.cleaned(noteDraft) ?? "")
                        }
                    }
                } label: {
                    Text("Save").modifier(QuietButtonLabel(stroke: Brand.hairline))
                }
                .buttonStyle(.plain)
                .disabled(model.working)
                .accessibilityIdentifier("clinic.noteSave")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: button builders

    private func primaryButton(_ title: String, landing: Bool = false,
                               _ work: @escaping () async throws -> Void) -> some View {
        Button {
            Task { await run(landing: landing, work) }
        } label: {
            actionLabel(title, fg: Brand.textOnNavy, bg: Brand.navy)
        }
        .disabled(model.working)
    }

    private func secondaryButton(_ title: String, landing: Bool = false,
                                 _ work: @escaping () async throws -> Void) -> some View {
        Button {
            Task { await run(landing: landing, work) }
        } label: {
            actionLabel(title, fg: Brand.navy, bg: Brand.surfaceRaised)
                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
        }
        .disabled(model.working)
    }

    private func destructiveButton(_ title: String, confirm: String, _ work: @escaping () async throws -> Void) -> some View {
        Button(role: .destructive) {
            // Ask first. The dialog's confirm button carries a DIFFERENT label
            // than this button, so "Cancel Registration" is never one ambiguous
            // tap away from "Cancel" meaning keep-my-spot.
            pending = PendingAction(title: title, confirmLabel: confirm, work: work)
        } label: {
            actionLabel(title, fg: Brand.Status.canceled.ink, bg: Brand.surfaceRaised)
                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
        }
        .disabled(model.working)
    }

    /// Apple's New Event editor, prefilled with the name and the times only.
    private var addToCalendarButton: some View {
        Button { addingToCalendar = true } label: {
            Label("Add to Calendar", systemImage: "calendar.badge.plus")
                .modifier(QuietButtonLabel(stroke: Brand.hairline))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("clinic.addToCalendar")
    }

    /// Sets or cancels the reminder at this player's opening. Two literal
    /// labels (not a ternary) so the copy gate sees both.
    private var reminderButton: some View {
        Button {
            Task { await toggleReminder() }
        } label: {
            Group {
                if reminderSet {
                    Label("Reminder set", systemImage: "bell.fill")
                } else {
                    Label("Remind me", systemImage: "bell")
                }
            }
            .modifier(QuietButtonLabel(stroke: reminderSet ? Brand.court : Brand.hairline))
        }
        .buttonStyle(.plain)
        .disabled(reminderBusy)
        .accessibilityIdentifier("clinic.remindMe")
        .accessibilityAddTraits(reminderSet ? .isSelected : [])
    }

    /// Asks iOS first when it has not been asked; if the answer is no, the
    /// button goes away (offersButton) and nothing else is said.
    private func toggleReminder() async {
        reminderBusy = true
        defer { reminderBusy = false }
        if reminderSet {
            RegistrationReminders.cancel(for: clinic.id)
            reminderSet = false
            return
        }
        let registrar = PushRegistrar.shared
        await registrar.refreshStatus()
        if registrar.status == .notDetermined { await registrar.requestPermission() }
        guard RegistrationReminder.canSchedule(status: registrar.status) else { return }
        reminderSet = await RegistrationReminders.set(for: clinic, isMember: isMember)
    }

    private func actionLabel(_ title: String, fg: Color, bg: Color) -> some View {
        Group {
            if model.working { ProgressView().tint(fg) }
            else { Text(title).brandFont(.button) }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: Brand.Layout.comfortableTapTarget)
        .background(bg, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
        .foregroundStyle(fg)
        .accessibilityIdentifier("clinic.primaryAction")
        .accessibilityLabel(title)
    }

    private var timeRange: String {
        clinic.startsAt.formatted(.dateTime.hour().minute())
        + " – "
        + clinic.endsAt.formatted(.dateTime.hour().minute())
    }
    private var durationLine: String {
        if let d = clinic.durationMinutes { return "\(d) min" }
        return "Clinic"
    }
}

/// Full width and a comfortable height like the page's actions, but white
/// with navy words: these two sit under the one primary action and must not
/// compete with it.
private struct QuietButtonLabel: ViewModifier {
    let stroke: Color
    func body(content: Content) -> some View {
        content
            .brandFont(.button)
            .foregroundStyle(Brand.navy)
            .frame(maxWidth: .infinity)
            .frame(minHeight: Brand.Layout.comfortableTapTarget)
            .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(stroke, lineWidth: Brand.Layout.borderWidth))
            .contentShape(RoundedRectangle(cornerRadius: Brand.Radius.md))
    }
}

/// The prompt inside the cutoff (decision 0013), for a player's own clinic
/// and a child's. The sentence is Tara's, from her 2026-09-16 answer to
/// question 40, with the hours the server's setting gives (3 since
/// 2026-09-21). The note is optional and is the person's own words.
struct LateCancelSheet: View {
    let cutoffHours: Int
    /// Cancels. Returns the line to show when the spot is still held, or nil
    /// when there is nothing left to do here.
    let confirm: (String) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var trimmed: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(alignment: .leading, spacing: Brand.Spacing.md) {
                // Tara's words, 2026-09-22 round-two review (decision 0016).
                Text("This cancellation is within \(cutoffHours) hours of clinic and the full clinic fee will apply. If an emergency, please leave a note below.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.textPrimary)
                    .accessibilityIdentifier("lateCancel.sentence")
                TextField("Note for \(Club.coach) (optional)", text: $note, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .accessibilityIdentifier("lateCancel.note")
                    .onChange(of: note) { _, new in note = ClinicNote.limited(new, to: ClinicNote.cancelLimit) }
                if let error {
                    Text(error)
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.Status.canceled.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("lateCancel.error")
                }
                Button {
                    sending = true
                    Task {
                        error = await confirm(trimmed)
                        sending = false
                        if error == nil { dismiss() }
                    }
                } label: {
                    Group {
                        if sending { ProgressView().tint(Brand.textOnNavy) }
                        else { Text("Cancel my spot").brandFont(.button) }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: Brand.Layout.comfortableTapTarget)
                    .foregroundStyle(Brand.textOnNavy)
                    .background(Brand.Status.canceled.ink, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                }
                .buttonStyle(.plain)
                .disabled(sending)
                .accessibilityIdentifier("lateCancel.confirm")
            }
            .padding(Brand.Spacing.pageMargin)
            }
            .background(Brand.surfaceGradient.ignoresSafeArea())
            .crispTopEdge()
            .navyTitle("Cancel Registration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Keep my spot") { dismiss() }
                    .disabled(sending)
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
            .onAppear { focused = true }
        }
        // The cancel is on its way: too late to say "keep my spot".
        .interactiveDismissDisabled(sending)
    }
}
