//
//  AdminJuniorsView.swift
//  FXETennis
//
//  Tara's junior sessions on her phone: the list, opened from Manage, and one
//  session's page (its classes, who is signed up, its drop-ins). She reads
//  and calls parents from here, and answers a drop-in. Prices, charges,
//  refunds, publishing and editing are on her laptop's Juniors tab.
//
//  Counts and caps are hers alone (hard rule 1). Never reuse a view from here
//  on a parent's screen.
//

import SwiftUI

// MARK: - The models

/// What the list reads, as a parameter so a failed read can be tested without
/// a network (AdminJuniorsTests); `.live` is the app's.
struct AdminJuniorsReads: Sendable {
    var sessions: @Sendable () async throws -> [AdminJuniorSession] = { try await AdminRepository.juniorSessions() }

    static let live = AdminJuniorsReads()
}

@MainActor
@Observable
final class AdminJuniorsModel {
    private(set) var sessions: [AdminJuniorSession] = []
    /// The sessions were read at least once: until then the page does not say
    /// there are none.
    var loaded: Bool { loads.shownLoad(.sessions) > 0 }
    /// What was on screen stays under it.
    var loadLine: String? { loads.missed.isEmpty ? nil : "Couldn't load juniors." }

    private enum Part { case sessions }
    private let reads: AdminJuniorsReads
    private var loads = LatestLoad<Part>()

    init(reads: AdminJuniorsReads = .live) { self.reads = reads }

    func load() async {
        let mine = loads.start()
        let answer = try? await reads.sessions()
        // Leaving the page stops its load: that is not a failure to report.
        if answer == nil, Task.isCancelled { return }
        if let rows = loads.take(mine, .sessions, answer) { sessions = rows }
    }
}

/// What a session's page reads, and its one write.
struct AdminJuniorSessionReads: Sendable {
    /// The session as it is now; nil if it is gone.
    var session: @Sendable (UUID) async throws -> AdminJuniorSession? = { id in
        try await AdminRepository.juniorSessions().first { $0.id == id }
    }
    var days: @Sendable (UUID) async throws -> [AdminJuniorDay] = { try await AdminRepository.juniorDays(session: $0) }
    var roster: @Sendable (UUID) async throws -> [AdminJuniorSignup] = { try await AdminRepository.juniorRoster(session: $0) }
    var dropins: @Sendable (UUID) async throws -> [AdminDropinRequest] = { try await AdminRepository.juniorDropins(session: $0) }
    var decide: @Sendable (UUID, Bool) async throws -> Void = { try await AdminRepository.decideDropin($0, approve: $1) }

    static let live = AdminJuniorSessionReads()
}

@MainActor
@Observable
final class AdminJuniorSessionModel {
    enum Part: Hashable {
        case session, days, roster, dropins

        /// Said in its own section, so a list that failed is never taken for
        /// an empty one.
        var line: String {
            switch self {
            case .session: "Couldn't load this session."
            case .days: "Couldn't load the classes."
            case .roster: "Couldn't load who is signed up."
            case .dropins: "Couldn't load drop-ins."
            }
        }
    }

    /// The row she opened, until the first load.
    private(set) var session: AdminJuniorSession
    private(set) var days: [AdminJuniorDay] = []
    private(set) var roster: [AdminJuniorSignup] = []
    private(set) var dropins: [AdminDropinRequest] = []
    var failures = ActionFailures()
    /// Drop-ins with an answer on its way, so a second tap cannot send another.
    private(set) var answering: Set<UUID> = []

    private let reads: AdminJuniorSessionReads
    private var loads = LatestLoad<Part>()

    init(session: AdminJuniorSession, reads: AdminJuniorSessionReads = .live) {
        self.session = session
        self.reads = reads
    }

    /// Read at least once: until then its section does not say it is empty.
    func loaded(_ part: Part) -> Bool { loads.shownLoad(part) > 0 }
    /// Set when the part could not be read. What was on screen stays under it.
    func loadLine(_ part: Part) -> String? { loads.missed.contains(part) ? part.line : nil }

    /// Each part draws as soon as it is here, whatever the others do.
    func load() async {
        let mine = loads.start(), id = session.id, reads = reads
        async let session: Void = readSession(mine)
        async let days: Void = readDays(mine)
        async let roster: Void = readRoster(mine)
        let answer = try? await reads.dropins(id)
        if let rows = take(mine, .dropins, answer) { dropins = rows }
        _ = await (session, days, roster)
    }

    /// Leaving the page stops its load: that is not a failure to report.
    private func take<Answer>(_ load: Int, _ part: Part, _ answer: Answer?) -> Answer? {
        if answer == nil, Task.isCancelled { return nil }
        return loads.take(load, part, answer)
    }

    private func readSession(_ load: Int) async {
        // Gone counts as not read: the page keeps the row she opened.
        let answer = (try? await reads.session(session.id)) ?? nil
        if let row = take(load, .session, answer) { session = row }
    }

    private func readDays(_ load: Int) async {
        let answer = try? await reads.days(session.id)
        if let rows = take(load, .days, answer) { days = rows }
    }

    private func readRoster(_ load: Int) async {
        let answer = try? await reads.roster(session.id)
        if let rows = take(load, .roster, answer) { roster = rows }
    }

    /// Approve and Decline stand on every request, a class that has started
    /// too, as on the laptop: the counts still name it.
    func canAnswer(_ row: AdminDropinRequest) -> Bool {
        !session.isCanceled && row.isRequest
    }

    /// One answer on one row, then the page again (AdminClinicsModel.answer).
    /// The row shows the answer at once, so a failed reload cannot offer it
    /// again.
    func answer(_ request: AdminDropinRequest, approve: Bool) async {
        guard dropins.contains(where: { $0.id == request.id && $0.isRequest }),
              answering.insert(request.id).inserted else { return }
        defer { answering.remove(request.id) }
        failures.clear(request.id)
        do {
            try await reads.decide(request.id, approve)
            loads.dropStarted()
            if let i = dropins.firstIndex(where: { $0.id == request.id }) {
                dropins[i].status = approve ? "approved" : "declined"
            }
        } catch {
            failures.add(request.id, who: PersonName.full(request.childFirstName, request.childLastName),
                         ServerRefusal.line(for: error, ServerRefusal.tara))
        }
        await load()
    }
}

// MARK: - The list

struct AdminJuniorsView: View {
    @State private var model: AdminJuniorsModel

    init(reads: AdminJuniorsReads = .live) {
        _model = State(initialValue: AdminJuniorsModel(reads: reads))
    }

    var body: some View {
        ZStack {
            CourtBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    if let line = model.loadLine {
                        FailedLine(text: line).accessibilityIdentifier("admin.juniors.loadLine")
                    }
                    let programs = AdminJuniors.programs(model.sessions, now: .now)
                    if !model.loaded {
                        if model.loadLine == nil { PlaceholderClinicCards() }
                    } else if programs.isEmpty {
                        Text("Nothing scheduled yet.")
                            .brandFont(.body)
                            .foregroundStyle(Brand.textSecondary)
                            .accessibilityIdentifier("admin.juniors.empty")
                    }
                    ForEach(programs) { program in
                        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                            SectionTitle(text: program.name)
                            ForEach(program.sessions) { session in
                                NavigationLink {
                                    AdminJuniorSessionView(session: session)
                                } label: {
                                    SessionFacts(session: session).juniorCard()
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("admin.juniors.session")
                            }
                        }
                    }
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .refreshable { await model.load() }
        }
        .crispTopEdge()
        .navyTitle("Juniors")
        .task { await model.load() }
        .reloadOnForeground { await model.load() }
        .onChange(of: NotificationRouter.shared.reloads) { Task { await model.load() } }
    }
}

// MARK: - One session

struct AdminJuniorSessionView: View {
    @State private var model: AdminJuniorSessionModel
    @Environment(\.dynamicTypeSize) private var typeSize

    init(session: AdminJuniorSession, reads: AdminJuniorSessionReads = .live) {
        _model = State(initialValue: AdminJuniorSessionModel(session: session, reads: reads))
    }

    var body: some View {
        ZStack {
            CourtBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                        if let line = model.loadLine(.session) { FailedLine(text: line) }
                        SessionFacts(session: model.session).juniorCard()
                    }
                    classes
                    signedUp
                    dropins
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .refreshable { await model.load() }
        }
        .actionFailures($model.failures)
        .crispTopEdge()
        .navyTitle(model.session.programName)
        .task { await model.load() }
        .reloadOnForeground { await model.load() }
        .onChange(of: NotificationRouter.shared.reloads) { Task { await model.load() } }
    }

    private var classes: some View {
        let ahead = AdminJuniors.classesAhead(model.days, endTime: model.session.endTime, now: .now)
        return section("Classes", .days, ahead, empty: "No classes ahead.") { day in
            VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
                Text(JuniorSessionWords.classDay(day.classDate))
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(Brand.textPrimary)
                CountsLine(counts: AdminJuniors.counts(day))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("admin.junior.day")
        }
    }

    private var signedUp: some View {
        section("Signed up", .roster, model.roster, empty: "Nobody is signed up yet.") { child in
            VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
                person(child.childFirstName, child.childLastName, age: child.age, member: child.wasMember)
                if child.isCanceled { StatusChip(.canceled) }
                fact(AdminJuniors.datesList("Can't attend", child.cantAttend), Brand.textPrimary)
                fact(AdminJuniors.datesList("No-show", child.noShows))
                fact(AdminJuniors.fee(child))
                phone(child.parentPhone, child: (child.childFirstName, child.childLastName),
                      parent: (child.parentFirstName, child.parentLastName))
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("admin.junior.child")
        }
    }

    private var dropins: some View {
        let rows = AdminJuniors.dropinsInOrder(model.dropins, endTime: model.session.endTime, now: .now)
        return section("Drop-ins", .dropins, rows, empty: "No drop-ins yet.") { row in
            VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
                person(row.childFirstName, row.childLastName, age: row.age, member: row.wasMember)
                fact("\(JuniorSessionWords.classDay(row.classDate)): \(AdminJuniors.dropinStatus(row.status))", Brand.textPrimary)
                if row.noShow == true { fact("No-show") }
                fact(AdminJuniors.fee(row))
                fact(row.walkinNote, Brand.textPrimary)
                phone(row.parentPhone, child: (row.childFirstName, row.childLastName),
                      parent: (row.parentFirstName, row.parentLastName))
                if model.canAnswer(row) {
                    buttons(Brand.Spacing.lg) {
                        answerButton("Approve", row, approve: true, id: "admin.junior.approve")
                        answerButton("Decline", row, approve: false, id: "admin.junior.decline")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("admin.junior.dropin")
        }
    }

    /// A heading, what could not be read, then the rows; the empty line only
    /// once the server has said there are none.
    private func section<Row: Identifiable, Content: View>(
        _ title: String, _ part: AdminJuniorSessionModel.Part, _ rows: [Row], empty: String,
        @ViewBuilder _ content: @escaping (Row) -> Content) -> some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            SectionTitle(text: title)
            if let line = model.loadLine(part) {
                FailedLine(text: line).accessibilityIdentifier("admin.junior.loadLine")
            }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        content(row)
                            .padding(.vertical, Brand.Spacing.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if row.id != rows.last?.id { Divider().background(Brand.hairline) }
                    }
                }
                .juniorCard(vertical: 0)
            } else if model.loaded(part) {
                Text(empty)
                    .brandFont(.body)
                    .foregroundStyle(Brand.textSecondary)
                    .juniorCard()
            } else if model.loadLine(part) == nil {
                PlaceholderRows(count: 2)
            }
        }
    }

    /// `member` is the price they signed up at, kept when they join later.
    private func person(_ first: String, _ last: String, age: Int?, member: Bool?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(first) \(last)")
                .brandFont(.bodyEmphasis)
                .foregroundStyle(Brand.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            fact([ProJuniors.ageLine(age), member.map { $0 ? "Member price" : "Non-member price" }]
                .compactMap { $0 }.joined(separator: ", "))
        }
    }

    @ViewBuilder private func fact(_ text: String?, _ color: Color = Brand.textSecondary) -> some View {
        if let text, !text.isEmpty {
            Text(text)
                .brandFont(.subheadline)
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The parent and their number, with Text and Call, as on a player's page.
    @ViewBuilder private func phone(_ number: String?, child: (String, String), parent: (String?, String?)) -> some View {
        let number = number?.trimmingCharacters(in: .whitespaces) ?? ""
        if number.isEmpty {
            fact(PersonName.full(parent.0, parent.1).map { "Parent: \($0)" })
            fact("No phone number")
        } else {
            Text("\(PlayerPhone.label(kind: "junior", playerFirst: child.0, playerLast: child.1, holderFirst: parent.0, holderLast: parent.1)): \(number)")
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("admin.junior.phone")
            buttons(Brand.Spacing.sm) {
                if let text = PlayerPhone.textURL(number) {
                    Link(destination: text) {
                        Label("Text", systemImage: "message")
                            .brandFont(.chip)
                            .foregroundStyle(Brand.textOnNavy)
                            .padding(.horizontal, Brand.Spacing.sm)
                            .frame(minHeight: Brand.Layout.minTapTarget)
                            .background(Capsule().fill(Brand.navy))
                    }
                    .accessibilityLabel("Text \(PersonName.full(parent.0, parent.1) ?? child.0)")
                    .accessibilityIdentifier("admin.junior.text")
                }
                if let call = PlayerPhone.callURL(number) {
                    Link(destination: call) {
                        Label("Call", systemImage: "phone")
                            .brandFont(.chip)
                            .foregroundStyle(Brand.navy)
                            .padding(.horizontal, Brand.Spacing.sm)
                            .frame(minHeight: Brand.Layout.minTapTarget)
                            .background(Capsule().fill(Brand.surfaceRaised))
                            .overlay(Capsule().stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
                    }
                    .accessibilityLabel("Call \(PersonName.full(parent.0, parent.1) ?? child.0)")
                    .accessibilityIdentifier("admin.junior.call")
                }
            }
        }
    }

    /// Side by side, or one above the other at the largest text sizes.
    private func buttons<Content: View>(_ spacing: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Brand.Spacing.xs))
            : AnyLayout(HStackLayout(spacing: spacing))
        return layout(content)
    }

    /// One tap, as in Action Needed, whose own row goes with the reload.
    private func answerButton(_ label: String, _ row: AdminDropinRequest, approve: Bool, id: String) -> some View {
        Button {
            Task {
                await model.answer(row, approve: approve)
                NotificationRouter.shared.requestReload()
            }
        } label: {
            Text(label)
                .brandFont(.chip)
                .foregroundStyle(Brand.navy)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.answering.contains(row.id))
        .accessibilityLabel("\(label) \(row.childFirstName) \(row.childLastName)")
        .accessibilityIdentifier(id)
    }
}

// MARK: - Shared pieces

/// A session's name, times, dates and counts: her card, and her page's top.
private struct SessionFacts: View {
    let session: AdminJuniorSession

    var body: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xxs) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.name)
                    .brandFont(.headline)
                    .foregroundStyle(Brand.navy)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if session.isCanceled {
                    StatusChip(.canceled)
                } else if session.isDraft {
                    Text("Draft")
                        .brandFont(.chip)
                        .foregroundStyle(Brand.textSecondary)
                }
            }
            Group {
                Text(AdminJuniors.whenLine(session))
                Text(AdminJuniors.datesLine(session))
                if let off = AdminJuniors.datesList("Days off", session.daysOff) { Text(off) }
            }
            .brandFont(.subheadline)
            .foregroundStyle(Brand.textSecondary)
            CountsLine(counts: AdminJuniors.counts(session))
        }
        .multilineTextAlignment(.leading)
    }
}

/// The counts, and a line of its own when one did not come.
private struct CountsLine: View {
    let counts: AdminJuniors.Counts

    var body: some View {
        if !counts.line.isEmpty {
            Text(counts.line)
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if counts.missing { FailedLine(text: AdminJuniors.countMissing) }
    }
}

private struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .brandFont(.chip)
            .foregroundStyle(Brand.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct FailedLine: View {
    let text: String

    var body: some View {
        Text(text)
            .brandFont(.subheadline)
            .foregroundStyle(Brand.Status.canceled.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension View {
    func juniorCard(vertical: CGFloat = Brand.Spacing.cardPadding) -> some View {
        self
            .padding(.vertical, vertical)
            .padding(.horizontal, Brand.Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
            .contentShape(Rectangle())
    }
}
