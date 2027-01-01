//
//  ProTodayView.swift
//  FXETennis
//
//  A pro's Today tab (decision 0025). Tara, 2026-09-28: "Let the pros see who
//  is coming to the clinics that day. I don't want the pros to invite people
//  from the player pool. See anything financial at all." And 2026-09-22: the
//  pros "can label them as no show, late cancellation, and see the clinic
//  list."
//
//  So this is Tara's roster with everything but two controls taken away:
//  today's clinics, who is You're In! and on which court, Came / No-show, and
//  Late cancel. No Player Pool, no Response Needed, no Invite, no Remove, no
//  court menu, no messages, no Paid, no charge, no capacity. The rows, the
//  toggle and the late-cancel alert are AdminClinicDetailView's, so a pro
//  who later gets more (Tara expects to let two of her pros see more,
//  eventually) finds the same screen with more on it.
//
//  THE TAB IS NOT A SECURITY CONTROL. pro_week() returns only these columns,
//  and only to a pro; both writes refuse any other day (tests/sql/pro_role.sql).
//
//  The week (20261107000002). Tara, 2026-11-06: "Allow pros to have access to
//  the week ahead and what players are signed up. Not just day of (right now
//  their tab says TODAY. Have it say manage or whatever like mine but their
//  ONLY capabilities are to assign courts and see who is in the clinic."
//  So the tab is Manage, it lists today and the six days after (pro_week),
//  and every row has Tara's court menu (pro_assign_court). Came / No-show and
//  Late cancel stay on today's clinics only, as the server allows.
//
//  The juniors (decision 0068, Tara's spec 05): each session class in the
//  week, its children with age, Session or Drop-In, Can't Attend, and the
//  parent's phone; Came / No-show on today's class once started; Requested
//  and Canceled drop-ins kept apart. No price, no paid flag: "Only Tara
//  controls money."
//
//  The 105 rounds (decision 0056). Tara, 2026-11-11: "Just wanna make sure
//  that they can position people on the courts like I can do now", and "I
//  think can change the rounds. That's totally fine. Probably need it in case
//  I'm out of town". A 105 in the week has Rounds, and a pro sets them as
//  Tara does, picking from clinic_round_people (decision 0054 had pros read
//  them only). The server holds the pro to the week (admin_set_round_court).
//

import SwiftUI

/// What the tab reads, as parameters so a failed read can be tested without a
/// network (ProTodayModelTests); `.live` is the app's.
struct ProWeekReads: Sendable {
    var week: @Sendable () async throws -> [ProTodayRow] = { try await ProRepository.week() }
    var juniors: @Sendable () async throws -> [ProJuniorRow] = { try await ProRepository.juniorWeek() }
    var cutoffHours: @Sendable () async throws -> Int = { try await RegistrationRepository.cancelCutoffHours() }

    static let live = ProWeekReads()
}

@MainActor
@Observable
final class ProTodayModel {
    private(set) var days: [ProDay] = []
    /// What could not be read. What was on screen stays.
    var loadLine: String? {
        if loads.missed.contains(.week) { return "Couldn't load clinics." }
        return loads.missed.contains(.juniors) ? "Couldn't load juniors." : nil
    }
    /// Taps that did not go through, one per row.
    var failures = ActionFailures()
    /// Rows with an action in flight, so a row disables itself.
    private(set) var busy: Set<UUID> = []
    /// app_settings.cancel_cutoff_hours (3, decision 0013), for Late cancel.
    private(set) var cutoffHours = 3

    /// nil until read once: the adults and the juniors come from two calls,
    /// and either failing must not take the other's list away.
    private var rows: [ProTodayRow]?
    private var juniors: [ProJuniorRow]?
    /// Nothing on this week, said only once both have been read.
    var isEmpty: Bool { rows != nil && juniors != nil && days.isEmpty }
    /// Still waiting for a first answer.
    var isLoading: Bool { days.isEmpty && !isEmpty && loadLine == nil }

    private let reads: ProWeekReads
    private var loads = LatestLoad<Part>()
    private enum Part { case week, juniors, cutoff }

    init(reads: ProWeekReads = .live) { self.reads = reads }

    func load(now: Date = .now) async {
        let mine = loads.start()
        let reads = reads
        async let weekRead = try? reads.week()
        async let juniorsRead = try? reads.juniors()
        async let cutoffRead = try? reads.cutoffHours()
        // The adults draw as soon as they are here.
        let newRows = await weekRead
        rows = loads.take(mine, .week, newRows) ?? rows
        days = ProToday.days(rows ?? [], juniors: juniors ?? [], now: now)
        let (newJuniors, newCutoff) = await (juniorsRead, cutoffRead)
        juniors = loads.take(mine, .juniors, newJuniors) ?? juniors
        cutoffHours = loads.take(mine, .cutoff, newCutoff) ?? cutoffHours
        days = ProToday.days(rows ?? [], juniors: juniors ?? [], now: now)
    }

    /// Runs one action, then reloads from the server rather than guessing: a
    /// player may have canceled, or Tara changed the row, meanwhile.
    func perform(_ id: UUID, who: String, _ work: () async throws -> Void) async {
        guard busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        failures.clear(id)
        do {
            try await work()
            loads.dropStarted()
        } catch {
            failures.add(id, who: who, ProToday.message(for: error))
        }
        await load()
    }
}

struct ProTodayView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model = ProTodayModel()
    @State private var lateCanceling: ProTodayPlayer?
    @State private var lateNote = ""
    /// A 105 whose rounds are open: the pro sets them in their week
    /// (decision 0056; 0054 had them read-only).
    @State private var roundsFor: ProTodayClinic?
    @State private var messagesFor: ProTodayClinic?
    @State private var walkinFor: ProJuniorClass?

    var body: some View {
        NavigationStack {
            ZStack {
                CourtBackdrop()

                ScrollView {
                    VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                        if let line = model.loadLine {
                            Text(line)
                                .brandFont(.subheadline)
                                .foregroundStyle(Brand.Status.canceled.ink)
                                .accessibilityIdentifier("pro.error")
                        }

                        if model.isLoading { PlaceholderClinicCards() }

                        if model.isEmpty {
                            Text("No clinics this week.")
                                .brandFont(.body)
                                .foregroundStyle(Brand.textSecondary)
                                .accessibilityIdentifier("pro.empty")
                        }

                        ForEach(model.days) { day in
                            // Tara's own section headings (AdminClinicsView.section).
                            Text(day.title.uppercased())
                                .brandFont(.chip)
                                .foregroundStyle(Brand.textSecondary)
                                .accessibilityAddTraits(.isHeader)
                                .accessibilityIdentifier("pro.day")
                            ForEach(day.clinics) { clinic in
                                clinicCard(clinic, today: day.isToday)
                            }
                            ForEach(day.juniors) { c in
                                juniorCard(c, today: day.isToday)
                            }
                        }
                    }
                    .padding(Brand.Spacing.pageMargin)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .refreshable { await model.load() }
            }
            .crispTopEdge()
            .bannerTitle("Manage")
            .actionFailures($model.failures)
        }
        // Late cancel: a player told the pro inside the cutoff. Tara's alert,
        // with her optional note, and without "The fee applies.": a pro is
        // told nothing about money.
        .alert(
            "Late cancel \(lateCanceling?.name ?? "")?",
            isPresented: Binding(get: { lateCanceling != nil }, set: { if !$0 { lateCanceling = nil } })
        ) {
            TextField("Note (optional)", text: $lateNote)
            Button("Late cancel", role: .destructive) {
                if let player = lateCanceling {
                    let note = lateNote
                    Task { await model.perform(player.id, who: player.name) {
                        try await ProRepository.markLateCancel(registration: player.id, note: note)
                    } }
                }
                lateCanceling = nil
            }
            Button("Keep", role: .cancel) { lateCanceling = nil }
        }
        .task { await model.load() }
        .reloadOnForeground { await model.load() }
        .sheet(item: $walkinFor) { c in
            ProWalkInSheet(juniorClass: c, onAdded: { await model.load() })
        }
        .sheet(item: $messagesFor) { ProBoardSheet(clinicId: $0.id, clinicName: $0.name) }
        .sheet(item: $roundsFor) { clinic in
            RoundsSheet(clinicId: clinic.id, clinicName: clinic.name, people: [], editable: true,
                        onSaved: { await model.load() },
                        loadPeople: { try await RoundsRepository.people(clinic: clinic.id) })
        }
    }

    // MARK: - One clinic

    private func pill(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon)
            .brandFont(.chip)
            .foregroundStyle(Brand.navy)
            .padding(.horizontal, Brand.Spacing.sm)
            .frame(minHeight: Brand.Layout.minTapTarget)
            .background(Capsule().fill(Brand.surfaceRaised))
            .overlay(Capsule().stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
    }

    private func clinicCard(_ clinic: ProTodayClinic, today: Bool) -> some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(clinic.name)
                .brandFont(.headline)
                .foregroundStyle(Brand.navy)
            // Dark, not the secondary grey: it sits straight on the court
            // photo, and pros read it courtside, in sun. With today's rows two
            // lines tall (2026-11-15) a later clinic's time landed on one of
            // the photo's white court lines, which Apple's audit samples
            // (accepted by name in AccessibilityAuditUITests, measured 12.7:1).
            Text(timeLine(startsAt: clinic.startsAt, endsAt: clinic.endsAt))
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textPrimary)
                .accessibilityIdentifier("pro.timeLine")

            let buttons = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Brand.Spacing.xs))
                : AnyLayout(HStackLayout(spacing: Brand.Spacing.xs))
            buttons {
                // A juniors clinic has no board.
                if !clinic.isJunior {
                    Button { messagesFor = clinic } label: { pill("Messages", "bubble.left.and.bubble.right") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("pro.messages")
                }
                // The rounds for a 105, which a pro sets too (decision 0056).
                // The week's rows carry no category, so the name decides, as
                // Tara names every 105.
                if Rounds.is105(name: clinic.name, category: nil) {
                    Button { roundsFor = clinic } label: { pill("Rounds", "square.grid.2x2") }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("pro.rounds")
                }
            }

            HStack {
                StatusChip(.youreIn)
                Spacer()
                Text("\(clinic.players.count)")
                    .brandFont(.chip)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityIdentifier("today.count")
            }

            if clinic.players.isEmpty {
                // On the raised card, like the rows: on the court backdrop it
                // failed the iOS 18 contrast audit (2026-11-07), once the week
                // brought clinics nobody is in yet.
                Text("Nobody is in yet.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: Brand.Layout.comfortableTapTarget, alignment: .leading)
                    .padding(.horizontal, Brand.Spacing.cardPadding)
                    .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
            } else {
                VStack(spacing: 0) {
                    ForEach(clinic.players) { player in
                        row(player, in: clinic, today: today)
                        if player.id != clinic.players.last?.id {
                            Divider().background(Brand.hairline)
                        }
                    }
                }
                .padding(.horizontal, Brand.Spacing.cardPadding)
                .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pro.clinic")
    }

    /// Side by side at the usual text sizes, stacked at the accessibility
    /// sizes, as ONE layout whose parts keep their identity when it changes.
    /// It was the roster's ViewThatFits, which builds two copies of the row
    /// and swaps them as the text grows: Apple's audit lost each text part way
    /// up the sizes and reported "Dynamic Type partially unsupported" on every
    /// name, court and toggle (2026-09-28). A long name wraps instead of being
    /// cut off ("text clipped", the same audit).
    ///
    /// On today's clinics the controls go on their own line under the name,
    /// at every size, as Tara's roster does once a clinic is over
    /// (`controlsBelow`). Court, Late cancel and Came side by side left the
    /// name one letter wide: a pro's screenshot of 2026-11-15, a long
    /// hyphenated name at a large text size just below the accessibility
    /// sizes, so the name broke into a column of letters. A week row has the
    /// court menu alone and keeps it beside the name.
    private func row(_ player: ProTodayPlayer, in clinic: ProTodayClinic, today: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize || today
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Brand.Spacing.xxs))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Brand.Spacing.sm))
        return layout {
            identity(player)
                .frame(maxWidth: .infinity, alignment: .leading)
            controls(player, in: clinic, today: today)
        }
        .padding(.vertical, Brand.Spacing.xs)
        .frame(minHeight: Brand.Layout.comfortableTapTarget)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pro.row")
    }

    /// The name, then the player's rating (decision 0066) and member status
    /// (Tara, 2026-12-10). The court
    /// is on the menu beside it, or under it on today's clinics.
    private func identity(_ player: ProTodayPlayer) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Brand.Spacing.xs) {
            Text(player.name)
                .brandFont(.bodyEmphasis)
                .foregroundStyle(Brand.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let rating = player.rating {
                Text(LevelGate.number(rating))
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityLabel("rated \(LevelGate.number(rating))")
                    .accessibilityIdentifier("pro.rating")
            }
            if let member = ProToday.memberLine(player.isMember) {
                Text(member)
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityIdentifier("pro.member")
            }
        }
    }

    /// The two controls, side by side; stacked too at the accessibility
    /// sizes, where side by side they no longer fit a phone's width.
    private func controls(_ player: ProTodayPlayer, in clinic: ProTodayClinic, today: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: Brand.Spacing.xs))
        return layout {
            courtMenu(player)
            if today {
                if ProToday.canLateCancel(clinic, cutoffHours: model.cutoffHours) {
                    lateCancelButton(player)
                }
                if ProToday.canMarkNoShow(clinic) { noShowToggle(player) }
            }
        }
    }

    /// Tara's court menu (AdminClinicDetailView.courtMenu) with only the
    /// courts in it: no Late cancel, no Remove.
    private func courtMenu(_ player: ProTodayPlayer) -> some View {
        Menu {
            CourtChoices { assign(player, $0) }
        } label: {
            Label(player.court.map { "Court \($0)" } ?? "Court", systemImage: "rectangle.split.2x1")
                .brandFont(.chip)
                .fixedSize()
                .foregroundStyle(player.court == nil ? Brand.textSecondary : Brand.navy)
                .frame(minHeight: Brand.Layout.minTapTarget)
        }
        .disabled(model.busy.contains(player.id))
        .accessibilityIdentifier("pro.court")
        .accessibilityLabel("\(player.name), \(player.court.map { "court \($0)" } ?? "no court"). Tap to change.")
    }

    private func assign(_ player: ProTodayPlayer, _ court: Int?) {
        guard court != player.court else { return }
        Task { await model.perform(player.id, who: player.name) {
            try await ProRepository.assignCourt(registration: player.id, court: court)
        } }
    }

    // MARK: - The two controls

    /// Tara's Came / No-show toggle (AdminClinicDetailView.noShowToggle).
    private func noShowToggle(_ player: ProTodayPlayer) -> some View {
        Button {
            Task { await model.perform(player.id, who: player.name) {
                try await ProRepository.setNoShow(registration: player.id, noShow: !player.noShow)
            } }
        } label: {
            Label(player.noShow ? "No-show" : "Came",
                  systemImage: player.noShow ? "person.fill.xmark" : "person.fill.checkmark")
                .brandFont(.chip)
                // One line, always: "Late cancel" broke in two on a long
                // name's row (seen on the simulator, 2026-09-28); the name
                // wraps instead.
                .fixedSize()
                .foregroundStyle(player.noShow ? Brand.Status.canceled.ink : Brand.textSecondary)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy.contains(player.id))
        .accessibilityIdentifier("pro.noShowToggle")
        .accessibilityLabel("\(player.name), \(player.noShow ? "no-show" : "came")")
    }

    private func lateCancelButton(_ player: ProTodayPlayer) -> some View {
        Button {
            lateNote = ""
            lateCanceling = player
        } label: {
            Text("Late cancel")
                .brandFont(.chip)
                .fixedSize()
                .foregroundStyle(Brand.Status.canceled.ink)
                .padding(.horizontal, Brand.Spacing.xs)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy.contains(player.id))
        .accessibilityIdentifier("pro.lateCancel")
        .accessibilityLabel("Late cancel \(player.name)")
    }

    // MARK: - Juniors (decision 0068)

    private func juniorCard(_ c: ProJuniorClass, today: Bool) -> some View {
        let canMark = ProJuniors.canMark(c, isToday: today)
        return VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(c.programName)
                .brandFont(.headline)
                .foregroundStyle(Brand.navy)
            Text(timeLine(startsAt: c.startsAt, endsAt: c.endsAt))
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textPrimary)
                .accessibilityIdentifier("pro.junior.timeLine")

            if c.coming.isEmpty {
                Text("Nobody is in yet.")
                    .brandFont(.body)
                    .foregroundStyle(Brand.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: Brand.Layout.comfortableTapTarget, alignment: .leading)
                    .padding(.horizontal, Brand.Spacing.cardPadding)
                    .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
            } else {
                juniorList(c.coming, classDate: c.classDate, canMark: canMark)
            }
            if !c.others.isEmpty {
                juniorList(c.others, classDate: c.classDate, canMark: false)
            }
            // Spec 05: "Add Walk-In -> Select existing child OR enter child
            // name, parent name and parent phone -> Record attendance."
            if ProJuniors.canAddWalkin(isToday: today) {
                Button { walkinFor = c } label: {
                    Label("Add Walk-In", systemImage: "person.badge.plus")
                        .brandFont(.chip)
                        .foregroundStyle(Brand.navy)
                        .frame(minHeight: Brand.Layout.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("pro.junior.addWalkin")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pro.junior.class")
    }

    private func juniorList(_ children: [ProJuniorChild], classDate: String, canMark: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(children) { child in
                juniorRow(child, classDate: classDate, canMark: canMark && child.kind.canMarkNoShow)
                if child.id != children.last?.id {
                    Divider().background(Brand.hairline)
                }
            }
        }
        .padding(.horizontal, Brand.Spacing.cardPadding)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
    }

    private func juniorRow(_ child: ProJuniorChild, classDate: String, canMark: Bool) -> some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: Brand.Spacing.xs) {
                Text(child.name)
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(Brand.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let age = ProJuniors.ageLine(child.age) {
                    Text(age)
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.textSecondary)
                }
            }
            // The kind in words, and Can't Attend when the parent said so.
            Text([child.kind.label, child.absent ? "Can't Attend" : nil].compactMap { $0 }.joined(separator: ", "))
                .brandFont(.subheadline)
                .foregroundStyle(child.absent || child.kind == .canceled ? Brand.Status.canceled.ink : Brand.textSecondary)
                .accessibilityIdentifier("pro.junior.kind")
            if let phone = child.parentPhone?.trimmingCharacters(in: .whitespaces), !phone.isEmpty {
                Text("\(PlayerPhone.label(kind: "junior", playerFirst: child.firstName, playerLast: child.lastName, holderFirst: child.parentFirstName, holderLast: child.parentLastName)): \(phone)")
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textPrimary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("pro.junior.phone")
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
                        .accessibilityIdentifier("pro.junior.text")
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
                        .accessibilityIdentifier("pro.junior.call")
                    }
                    if canMark {
                        Spacer(minLength: 0)
                        juniorNoShowToggle(child, classDate: classDate)
                    }
                }
            } else if canMark {
                juniorNoShowToggle(child, classDate: classDate)
            }
        }
        .padding(.vertical, Brand.Spacing.xs)
        .frame(maxWidth: .infinity, minHeight: Brand.Layout.comfortableTapTarget, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pro.junior.row")
    }

    /// The same Came / No-show toggle as a clinic row's.
    private func juniorNoShowToggle(_ child: ProJuniorChild, classDate: String) -> some View {
        Button {
            Task { await model.perform(child.id, who: child.name) {
                try await ProRepository.setJuniorNoShow(child, classDate: classDate, noShow: !child.noShow)
            } }
        } label: {
            Label(child.noShow ? "No-show" : "Came",
                  systemImage: child.noShow ? "person.fill.xmark" : "person.fill.checkmark")
                .brandFont(.chip)
                .fixedSize()
                .foregroundStyle(child.noShow ? Brand.Status.canceled.ink : Brand.textSecondary)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy.contains(child.id))
        .accessibilityIdentifier("pro.junior.noShowToggle")
        .accessibilityLabel("\(child.name), \(child.noShow ? "no-show" : "came")")
    }

    private func timeLine(startsAt: Date, endsAt: Date) -> String {
        startsAt.formatted(.dateTime.hour().minute()) + " to " + endsAt.formatted(.dateTime.hour().minute())
    }

}
