//
//  ChildSessionsSection.swift
//  FXETennis
//
//  The Sessions section of a child's page (juniors phase 2, decision 0063,
//  spec 02), the members' site's "juniors sessions" in the app: each session
//  open to this child with its dates, times, days off and the child's two
//  prices, and the one thing the parent can do (Register for Session behind a
//  confirm, when registration opens, Drop-in only, approval first, or
//  closed). Under every session the child is not signed up for: Request
//  Drop-In for dates still to come, and each asked date with its chip and,
//  before class, Cancel. A signed-up child: You're In!, Can't Attend for a
//  date, and the dates already reported.
//
//  Never a cap, a count, spots left, another child, a court or a place (hard
//  rule 1): junior_sessions_for_child has none of them to give. The server
//  decides every write (hard rule 3); a refusal is one line under its session,
//  and a card refusal opens the card step as a clinic's does.
//
//  "Register for Session", "Request Drop-In" and "Can't Attend" are Tara's
//  labels (spec of 2026-11-07); "Drop-ins are only when there is space." is
//  her 2026-12-01 text. "Drop In", for a program that needs no approval
//  (decision 0070), is John's of 2026-12-13. Every other word is the site's
//  chrome (docs/copy-review.md).
//

import SwiftUI

struct ChildSessionsSection: View {
    let model: JuniorsModel
    let child: Child
    /// The waiver refusal opens the child's waiver page.
    let openWaiver: () -> Void
    /// Request Approval for a program, or nil when there is nothing to ask
    /// (issue 203 ask 3: the same sheet as the Programs card).
    let requestApproval: (UUID?, String?) -> (() -> Void)?

    @Environment(SessionStore.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var working = false
    /// One session's line after an action, as the site's flash.
    @State private var notice: (session: UUID, line: String)?
    /// Sessions whose drop-in days she opened (see `dropins`).
    @State private var showingDays: Set<UUID> = []
    /// Drop-in dates picked, per session.
    @State private var picked: [UUID: Set<String>] = [:]
    /// The Can't Attend date chosen, per session.
    @State private var cantDate: [UUID: String] = [:]
    @State private var pending: Pending?

    private enum Pending: Identifiable {
        case register(JuniorSession)
        case cancelSignup(JuniorSession, signup: UUID)
        case cancelDropin(JuniorSession, JuniorDropinRow)
        case cantAttend(JuniorSession, signup: UUID, date: String)

        var id: String {
            switch self {
            case .register(let s): return "r\(s.id)"
            case .cancelSignup(_, let id): return "s\(id)"
            case .cancelDropin(_, let r): return "c\(r.id)"
            case .cantAttend(let s, _, let d): return "a\(s.id)\(d)"
            }
        }
    }

    private var sessions: [JuniorSession] { model.sessions[child.id] ?? [] }

    var body: some View {
        SectionBlock(title: "Sessions") {
            VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
                if let line = model.sessionsError[child.id] {
                    Text(line)
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.Status.canceled.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("sessions.loadError")
                }
                if model.sessions[child.id] == nil {
                    if model.sessionsError[child.id] == nil { PlaceholderRows() }
                } else if sessions.isEmpty {
                    EmptyLine("No sessions yet")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Brand.Spacing.cardPadding)
                        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
                        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
                        .accessibilityIdentifier("sessions.empty")
                } else {
                    // Redrawn at each opening and class start, so Register
                    // appears on the second, as on the clinic page.
                    TimelineView(.explicit(RedrawSchedule.at(sessions.flatMap { JuniorSessionPlan.moments($0) }))) { _ in
                        VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
                            ForEach(sessions) { s in card(s, now: .now) }
                        }
                    }
                }
            }
        }
        // Signed, or a card saved: the line that asked for it is out of date.
        .onChange(of: session.stepsPassed) { old, new in if new > old { notice = nil } }
        .onChange(of: child.waiverStatus) { _, new in if new == .signed { notice = nil } }
        .confirmationDialog(Text(pendingQuestion), isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { p in
            switch p {
            case .register(let s):
                Button("Register for Session") { Task { await signUp(s) } }
                    .accessibilityIdentifier("session.confirmRegister")
                Button("Cancel", role: .cancel) {}
            case .cancelSignup(let s, let id):
                Button("Yes, cancel", role: .destructive) { Task { await cancelSignup(s, id) } }
                    .accessibilityIdentifier("session.confirmCancelSignup")
                Button("Keep it", role: .cancel) {}
                    .accessibilityIdentifier("session.keepSignup")
            case .cancelDropin(let s, let row):
                Button("Yes, cancel", role: .destructive) { Task { await cancelDropin(s, row) } }
                    .accessibilityIdentifier("session.confirmCancelDropin")
                Button("Keep it", role: .cancel) {}
                    .accessibilityIdentifier("session.keepDropin")
            case .cantAttend(let s, let signup, let date):
                Button("Can't Attend") { Task { await cantAttend(s, signup: signup, date: date) } }
                    .accessibilityIdentifier("session.confirmCantAttend")
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var pendingQuestion: String {
        switch pending {
        case .register(let s)?: return JuniorSessionWords.registerQuestion(child: child.firstName, program: s.programName)
        case .cancelSignup(let s, _)?: return JuniorSessionWords.cancelSignupQuestion(child: child.firstName, program: s.programName)
        case .cancelDropin(_, let row)?: return JuniorSessionWords.cancelDropinQuestion(row.date)
        case .cantAttend(_, _, let date)?: return JuniorSessionWords.cantAttendQuestion(child: child.firstName, date: date)
        case nil: return ""
        }
    }

    // MARK: one session

    private func card(_ s: JuniorSession, now: Date) -> some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            Text(s.programName)
                .brandFont(.headline)
                .foregroundStyle(Brand.navy)
                .accessibilityIdentifier("session.program")
            if !s.title.isEmpty && s.title != s.programName {
                Text(s.title)
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityIdentifier("session.title")
            }
            line("calendar", JuniorSessionWords.datesLine(s), id: "session.dates")
            line("clock", JuniorSessionWords.timesLine(s), id: "session.times")
            if let days = JuniorSessionWords.daysOffLine(s) {
                Text(days)
                    .brandFont(.caption)
                    .foregroundStyle(Brand.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("session.daysOff")
            }
            if let prices = JuniorSessionWords.pricesLine(s) {
                line("tennisball", prices, id: "session.prices")
            }
            if let notice, notice.session == s.id {
                Text(notice.line)
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.Status.canceled.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("session.notice")
            }
            action(s, now: now)
                .padding(.top, Brand.Spacing.xs)
            dropins(s, now: now)
        }
        .padding(Brand.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session.card")
    }

    private func line(_ symbol: String, _ text: String, id: String) -> some View {
        Label(text, systemImage: symbol)
            .brandFont(.subheadline)
            .foregroundStyle(Brand.textSecondary)
            .accessibilityIdentifier(id)
    }

    private func muted(_ text: String, id: String) -> some View {
        Text(text)
            .brandFont(.subheadline)
            .foregroundStyle(Brand.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func action(_ s: JuniorSession, now: Date) -> some View {
        switch JuniorSessionPlan.action(s, now: now) {
        case .youreIn:
            youreIn(s, now: now)
        case .waiting(let id):
            Text(JuniorSessionCopy.signupWaitingLine)
                .brandFont(.body)
                .foregroundStyle(Brand.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("session.waiting")
            Button("Cancel") { pending = .cancelSignup(s, signup: id) }
                .brandFont(.subheadline)
                .foregroundStyle(Brand.Status.canceled.ink)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .disabled(working)
                .accessibilityIdentifier("session.cancelSignup")
        case .declined:
            Text(JuniorSessionWords.signupDeclinedLine(child: child.firstName, program: s.programName))
                .brandFont(.body)
                .foregroundStyle(Brand.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("session.declined")
        case .dropinOnly:
            muted("Drop-in only", id: "session.dropinOnly")
        case .opens(let moment):
            muted(JuniorSessionWords.opensLine(moment), id: "session.opens")
        case .closed:
            muted(JuniorSessionCopy.closedLine, id: "session.closed")
        case .askApproval:
            muted(JuniorSessionCopy.askApprovalLine, id: "session.askApproval")
            if let ask = requestApproval(s.programId, s.approvalStatus) {
                Button(action: ask) {
                    Text("Request Approval")
                        .brandFont(.button)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: Brand.Layout.comfortableTapTarget)
                        .foregroundStyle(Brand.textOnNavy)
                        .background(Brand.navy, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                }
                .buttonStyle(.plain)
                .disabled(working)
                .accessibilityLabel("Request Approval for \(s.programName)")
                .accessibilityIdentifier("session.requestApproval")
            }
        case .register:
            Button { pending = .register(s) } label: {
                Text("Register for Session")
                    .brandFont(.button)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: Brand.Layout.comfortableTapTarget)
                    .foregroundStyle(Brand.textOnNavy)
                    .background(Brand.navy, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
            }
            .buttonStyle(.plain)
            .disabled(working)
            .accessibilityIdentifier("session.register")
        }
    }

    /// You're In!, the dates already reported, and Can't Attend for a date.
    @ViewBuilder
    private func youreIn(_ s: JuniorSession, now: Date) -> some View {
        let reported = JuniorSessionPlan.cantAttendReported(s, bookings: model.bookings)
        let ahead = JuniorSessionPlan.cantAttendDatesOffered(s, bookings: model.bookings, now: now)
        VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
            StatusChip(.youreIn)
                .accessibilityIdentifier("session.youreIn")
            ForEach(reported, id: \.self) { date in
                Text(JuniorSessionWords.cantAttendLine(date))
                    .brandFont(.caption)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityIdentifier("session.cantAttendReported")
            }
            if let signup = s.mySignupId, let first = ahead.first {
                let chosen = ahead.contains(cantDate[s.id] ?? "") ? cantDate[s.id]! : first
                HStack(spacing: Brand.Spacing.xs) {
                    Text("Date")
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.textSecondary)
                    Picker("Date", selection: Binding(
                        get: { chosen }, set: { cantDate[s.id] = $0 }
                    )) {
                        ForEach(ahead, id: \.self) { d in
                            Text(JuniorSessionWords.classDay(d)).tag(d)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(Brand.navy)
                    .accessibilityIdentifier("session.cantAttendDate")
                }
                Button { pending = .cantAttend(s, signup: signup, date: chosen) } label: {
                    Text("Can't Attend")
                        .brandFont(.button)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: Brand.Layout.minTapTarget)
                        .foregroundStyle(Brand.navy)
                        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
                }
                .buttonStyle(.plain)
                .disabled(working)
                .accessibilityIdentifier("session.cantAttend")
            }
        }
    }

    /// Request Drop-In (Drop In where the program needs no approval,
    /// decision 0070), and each date already asked for. Any session the
    /// child is not signed up for, full or not (decision 0063 §3).
    @ViewBuilder
    private func dropins(_ s: JuniorSession, now: Date) -> some View {
        let offered = JuniorSessionPlan.dropinDatesOffered(s, child: child.id, bookings: model.bookings, now: now)
        let rows = JuniorSessionPlan.dropinRows(s, child: child.id, bookings: model.bookings, now: now)
        let shown = !offered.isEmpty || !rows.isEmpty
        // Tara, 2026-12-28: "There's confusion with people clicking on the
        // days under drop-in and not registering for the clinic." While the
        // session can be registered for, its days wait behind Request Drop-In.
        let daysHidden = JuniorSessionPlan.hidesDropinDays(s, now: now) && !showingDays.contains(s.id)
        if !s.isSignedUp && (shown || s.dropinsOpenLater) {
            let chosen = (picked[s.id] ?? []).intersection(offered)
            VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                if s.dropinsOpenLater {
                    Text(JuniorSessionCopy.dropinsOpenLaterLine)
                        .brandFont(.body)
                        .foregroundStyle(Brand.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("session.dropinsOpenLater")
                }
                if shown {
                    Text(JuniorSessionCopy.dropinSpaceLine)
                        .brandFont(.body)
                        .foregroundStyle(Brand.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("session.dropinSpace")
                }
                if shown && JuniorSessionPlan.showsDropinConfirmLine(s, rows: rows) {
                    Text(JuniorSessionCopy.dropinConfirmLine)
                        .brandFont(.caption)
                        .foregroundStyle(Brand.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("session.dropinConfirm")
                }
                if !offered.isEmpty && daysHidden {
                    Button { showingDays.insert(s.id) } label: {
                        dropinLabel(s, ink: Brand.navy, line: Brand.navy)
                    }
                    .buttonStyle(.plain)
                    .disabled(working)
                    .accessibilityIdentifier("session.showDropins")
                } else if !offered.isEmpty {
                    LazyVGrid(columns: [typeSize.isAccessibilitySize ? GridItem(.flexible())
                                                                       : GridItem(.adaptive(minimum: 116), spacing: Brand.Spacing.xs)],
                              alignment: .leading, spacing: Brand.Spacing.xs) {
                        ForEach(offered, id: \.self) { d in
                            datePill(s, date: d, on: chosen.contains(d))
                        }
                    }
                    Button {
                        Task { await requestDropins(s, dates: offered.filter(chosen.contains)) }
                    } label: {
                        dropinLabel(s, ink: chosen.isEmpty ? Brand.textSecondary : Brand.navy,
                                    line: chosen.isEmpty ? Brand.hairline : Brand.navy)
                    }
                    .buttonStyle(.plain)
                    .disabled(chosen.isEmpty || working)
                    .accessibilityIdentifier("session.requestDropins")
                }
                ForEach(rows) { row in dropinRow(s, row) }
                textTara(s, asking: JuniorSessionPlan.textTaraDates(rows, startTime: s.startTime, now: now))
            }
            .padding(.top, Brand.Spacing.sm)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("session.dropins")
        }
    }

    private func dropinLabel(_ s: JuniorSession, ink: Color, line: Color) -> some View {
        Text(JuniorSessionCopy.dropinButton(needsApproval: s.needsApproval))
            .brandFont(.button)
            .frame(maxWidth: .infinity)
            .frame(minHeight: Brand.Layout.minTapTarget)
            .foregroundStyle(ink)
            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md)
                .stroke(line, lineWidth: Brand.Layout.borderWidth))
            .contentShape(Rectangle())
    }

    /// Text Tara for Faster Approval, while a date is still asking and Tara
    /// has set her number (spec 02, John's B1 of 2026-12-11).
    @ViewBuilder
    private func textTara(_ s: JuniorSession, asking: [String]) -> some View {
        if !asking.isEmpty, let phone = model.taraTextPhone,
           let url = JuniorSessionCopy.textTaraURL(
               phone: phone,
               body: JuniorSessionCopy.textTaraBody(child: child.firstName, program: s.programName,
                                                    dates: asking, startTime: s.startTime)) {
            Link(destination: url) {
                Text(JuniorSessionCopy.textTaraButton)
                    .brandFont(.button)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: Brand.Layout.minTapTarget)
                    .foregroundStyle(Brand.navy)
                    .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md)
                        .stroke(Brand.navy, lineWidth: Brand.Layout.borderWidth))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("session.textTara")
        }
    }

    private func datePill(_ s: JuniorSession, date: String, on: Bool) -> some View {
        Button {
            var set = picked[s.id] ?? []
            if set.contains(date) { set.remove(date) } else { set.insert(date) }
            picked[s.id] = set
        } label: {
            Text(JuniorSessionWords.classDay(date))
                .brandFont(.subheadline)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(minHeight: Brand.Layout.minTapTarget)
                .foregroundStyle(on ? Brand.textOnNavy : Brand.navy)
                .background(on ? Brand.navy : Brand.surfaceRaised, in: Capsule())
                .overlay(Capsule().stroke(Brand.navy, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("session.dropinDate")
    }

    private func dropinRow(_ s: JuniorSession, _ row: JuniorDropinRow) -> some View {
        typeSize.rowOrStack(spacing: Brand.Spacing.sm) {
            Text(JuniorSessionWords.classDay(row.date))
                .brandFont(.body)
                .foregroundStyle(Brand.textPrimary)
            Spacer(minLength: Brand.Spacing.xs)
            DropinChip(status: row.status)
            if row.canCancel {
                Button("Cancel") { pending = .cancelDropin(s, row) }
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.Status.canceled.ink)
                    .frame(minHeight: Brand.Layout.minTapTarget)
                    .disabled(working)
                    .accessibilityIdentifier("session.cancelDropin")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("session.dropinRow")
    }

    // MARK: actions

    private func signUp(_ s: JuniorSession) async {
        await run(s.id) { try await JuniorsRepository.signUp(session: s.id, child: child.id) }
    }

    private func cancelSignup(_ s: JuniorSession, _ id: UUID) async {
        await run(s.id) { try await JuniorsRepository.cancelSignup(id) }
    }

    private func requestDropins(_ s: JuniorSession, dates: [String]) async {
        guard !dates.isEmpty else { return }
        await run(s.id) {
            try await JuniorsRepository.requestDropins(session: s.id, child: child.id, dates: dates)
        }
    }

    private func cancelDropin(_ s: JuniorSession, _ row: JuniorDropinRow) async {
        await run(s.id) { try await JuniorsRepository.cancelDropin(row.id) }
    }

    private func cantAttend(_ s: JuniorSession, signup: UUID, date: String) async {
        await run(s.id) { try await JuniorsRepository.cantAttend(signup: signup, date: date) }
    }

    /// Every write goes through here: the reload shows what the server
    /// decided, a refusal is one line under its session, and a card or
    /// waiver refusal opens the step that fixes it.
    private func run(_ sessionId: UUID, _ work: @escaping () async throws -> Void) async {
        working = true
        notice = nil
        defer { working = false }
        do {
            try await work()
            picked[sessionId] = nil
            await model.loadSessions(for: child.id)
        } catch {
            let out = JuniorSessionPlan.outcome(for: error)
            await model.loadSessions(for: child.id)
            if let line = out.notice { notice = (sessionId, line) }
            switch out.reopens {
            // Tara's juniors sentence on the card step (2026-12-02).
            case .card?: await session.reopen(.card, policy: .juniors)
            case .cardDeclined?: await session.reopen(.cardDeclined, policy: .juniors)
            case .waiver?: openWaiver()
            case nil: break
            }
        }
    }
}

/// A drop-in date's chip: the word, with the status colours and shape.
struct DropinChip: View {
    let status: JuniorDropinStatus

    var body: some View {
        let look = status.look
        HStack(spacing: Brand.Spacing.xxs) {
            Image(systemName: look.symbolName)
                .imageScale(.small)
            Text(status.label)
                .fixedSize(horizontal: false, vertical: true)
        }
        .brandFont(.chip)
        .foregroundStyle(look.ink)
        .padding(.horizontal, Brand.Spacing.xs)
        .padding(.vertical, Brand.Spacing.xxs)
        .background(look.tint, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.label)
        .accessibilityIdentifier("dropin.status")
    }
}
