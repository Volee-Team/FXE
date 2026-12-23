//
//  MyChildrenView.swift
//  FXETennis
//
//  Juniors phase 1 (decision 0061). Tara's flow, spec 01: "Profile → My
//  Children → Add a Child. Collect child name and birthday. Support multiple
//  children." Each child opens their own page: the waiver signed for them,
//  the programs, and Request Approval for the ones that need Tara's yes.
//
//  A child is never the session's player (decision 0057). Phase 2 (decision
//  0063): under Programs, the family's Bookings (my_junior_bookings): each
//  child's sessions and each drop-in still to come, a tap opening the child.
//

import SwiftUI

/// The parent's children, programs, approvals, bookings and each child's
/// sessions, shared by the list and a child's page so a change on one shows
/// on the other.
@MainActor @Observable
final class JuniorsModel {
    var children: [Child] = []
    var programs: [JuniorProgram] = []
    var approvals: [ProgramApproval] = []
    /// Every sign-up and drop-in of this family's children (phase 2).
    var bookings: [JuniorBooking] = []
    /// Each child's sessions, loaded when their page opens; nil until then.
    var sessions: [UUID: [JuniorSession]] = [:]
    /// Each child's juniors clinics, such as Elite days (J8), loaded with
    /// the sessions; nil until then.
    var clinics: [UUID: [JuniorClinic]] = [:]
    /// Each child's programs (decision 0065: outside the child's ages is not
    /// listed), loaded with the sessions; nil until then.
    var childPrograms: [UUID: [JuniorProgram]] = [:]
    /// The last sessions load for a child failed; what is on screen may be old.
    var sessionsError: [UUID: String] = [:]
    /// Tara's texting number, nil until she sets one: no Text Tara button then.
    var taraTextPhone: String?
    var loading = false
    var loaded = false
    /// The last load failed; what is on screen may be old.
    var loadError: String?

    func load() async {
        loading = true
        defer { loading = false }
        do {
            async let kids = JuniorsRepository.myChildren()
            async let progs = JuniorsRepository.programs()
            async let asks = JuniorsRepository.myApprovals()
            // Leniently, as the members' site: the Bookings list is extra,
            // and a failure keeps the children on screen.
            async let books: [JuniorBooking]? = try? JuniorsRepository.myBookings()
            // Leniently too: without it there is just no Text Tara button.
            async let phone: Result<String?, Error> = Result { try await JuniorsRepository.taraTextPhone() }
            let (k, p, a) = try await (kids, progs, asks)
            // A failed read keeps the number shown; only a real answer changes it.
            if case .success(let number) = await phone { taraTextPhone = number }
            children = k
            programs = p
            approvals = a
            if let b = await books { bookings = b }
            loadError = nil
            loaded = true
        } catch {
            let failure = RequestFailure(error)
            if failure == .cancelled { return }
            loadError = failure.line ?? JuniorCopy.loadFailedLine
        }
    }

    func child(_ id: UUID) -> Child? { children.first { $0.id == id } }

    /// A child's sessions and the family's bookings together, so a session
    /// card never pairs fresh sessions with old drop-ins. Both or neither: a
    /// failure keeps what was shown and says so. A child no longer on the
    /// account (not_your_child) has no sessions; the page says the child is
    /// gone.
    func loadSessions(for child: UUID) async {
        do {
            async let s = JuniorsRepository.sessions(child: child)
            async let b = JuniorsRepository.myBookings()
            async let c = JuniorsRepository.clinics(child: child)
            // Leniently: a server without the per-child list (before
            // 20261207000001) answers 404: the last list, else the full one,
            // stands in. The server still refuses a sign-up outside the ages.
            async let g: [JuniorProgram]? = try? JuniorsRepository.programs(child: child)
            async let phone: Result<String?, Error> = Result { try await JuniorsRepository.taraTextPhone() }
            let (rows, books, days) = try await (s, b, c)
            if case .success(let number) = await phone { taraTextPhone = number }
            clinics[child] = days
            childPrograms[child] = await g ?? childPrograms[child] ?? programs
            sessions[child] = rows
            bookings = books
            sessionsError[child] = nil
        } catch {
            let failure = RequestFailure(error)
            if failure == .cancelled { return }
            if failure == .other, String(describing: error).contains("not_your_child") {
                sessions[child] = []
                clinics[child] = []
                sessionsError[child] = nil
                return
            }
            sessionsError[child] = failure.line ?? JuniorCopy.programsLoadFailedLine
        }
    }
}

struct MyChildrenView: View {
    @State private var model = JuniorsModel()
    @State private var adding = false

    var body: some View {
        ZStack {
            CourtBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    if let loadError = model.loadError {
                        Text(loadError)
                            .brandFont(.subheadline)
                            .foregroundStyle(Brand.Status.canceled.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("children.loadError")
                        if !model.loaded {
                            Button("Try again") { Task { await model.load() } }
                                .brandFont(.button)
                                .accessibilityIdentifier("children.retry")
                        }
                    }

                    if model.loading && !model.loaded {
                        PlaceholderRows()
                    } else if model.loaded {
                        if model.children.isEmpty {
                            // On the raised card the children's list uses: on the
                            // court backdrop this line failed the iOS 18 contrast
                            // audit on the iPhone SE in either ink (2026-11-21), as
                            // the clinic page's price line did.
                            EmptyLine("No children added yet.")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, Brand.Spacing.cardPadding)
                                .padding(.vertical, Brand.Spacing.sm)
                                .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
                                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
                                .accessibilityIdentifier("children.empty")
                        } else {
                            // Tara, 2026-12-07: "Or maybe just say 'click on
                            // your child's name to register your player'"
                            // (decision 0066).
                            Text("Click on your child's name to register your player.")
                                .brandFont(.bodyEmphasis)
                                .foregroundStyle(Brand.navy)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("children.registerHint")
                            VStack(spacing: 0) {
                                ForEach(model.children) { child in
                                    NavigationLink {
                                        ChildDetailView(model: model, childId: child.id)
                                    } label: {
                                        ChildRow(child: child)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("children.row")
                                    if child.id != model.children.last?.id {
                                        Divider().overlay(Brand.hairline)
                                    }
                                }
                            }
                            .padding(.horizontal, Brand.Spacing.cardPadding)
                            .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
                            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
                        }
                    }

                    Button { adding = true } label: {
                        FilledButtonLabel("Add a Child", icon: "plus")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("children.add")

                    NavigationLink {
                        JuniorProgramsView(model: model)
                    } label: {
                        OutlinedButtonLabel("Programs", icon: "list.bullet")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("children.programs")

                    bookingsSection
                }
                .padding(Brand.Spacing.pageMargin)
            }
            .crispTopEdge()
        }
        .navyTitle("My Children")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .refreshable { await model.load() }
        // Tara's answer (an approval, a drop-in) shows without a pull.
        .reloadOnForeground { await model.load() }
        .onChange(of: NotificationRouter.shared.reloads) { Task { await model.load() } }
        .sheet(isPresented: $adding, onDismiss: { Task { await model.load() } }) {
            ChildFormView(child: nil)
        }
    }
}

extension MyChildrenView {
    /// The family's bookings (phase 2): each child's sessions and each
    /// drop-in still to come. Nothing about anyone else's. Hidden when empty,
    /// as on the members' site.
    @ViewBuilder fileprivate var bookingsSection: some View {
        let items = JuniorSessionPlan.familyBookings(model.bookings, now: .now)
        if model.loaded && !items.isEmpty {
            SectionBlock(title: "Bookings") {
                VStack(spacing: 0) {
                    ForEach(items) { b in
                        NavigationLink {
                            ChildDetailView(model: model, childId: b.childId)
                        } label: {
                            BookingRow(booking: b)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bookings.row")
                        if b.id != items.last?.id {
                            Divider().overlay(Brand.hairline)
                        }
                    }
                }
                .padding(.horizontal, Brand.Spacing.cardPadding)
                .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
                .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
            }
        }
    }
}

/// "Ava, Red Dot" over "Mondays at 4:00 PM", and You're In! or the drop-in's chip.
private struct BookingRow: View {
    let booking: JuniorBooking
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        typeSize.rowOrStack(spacing: Brand.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(JuniorSessionWords.bookingTitle(booking))
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(Brand.navy)
                    .multilineTextAlignment(.leading)
                Text(JuniorSessionWords.bookingWhen(booking))
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: Brand.Spacing.sm)
            if let status = booking.dropinStatus {
                DropinChip(status: status)
            } else {
                StatusChip(.youreIn)
            }
        }
        .padding(.vertical, Brand.Spacing.sm)
        .frame(minHeight: Brand.Layout.comfortableTapTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Name, then age and waiver on one line.
private struct ChildRow: View {
    let child: Child

    /// "Age 8, waiver needed", or the waiver alone ("Waiver needed") when
    /// there is no age. A comma, not a dot (decision 0034); John approved
    /// the wording 2026-11-30.
    private var statusLine: Text {
        let waiver = JuniorCopy.rowWaiverLine(child.waiverStatus)
        guard let age = child.age else { return Text(waiver) }
        return Text("Age \(age), ") + Text(waiver.prefix(1).lowercased() + waiver.dropFirst())
    }

    var body: some View {
        HStack(alignment: .center, spacing: Brand.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(child.fullName)
                    .brandFont(.bodyEmphasis)
                    .foregroundStyle(Brand.navy)
                    .multilineTextAlignment(.leading)
                statusLine
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: Brand.Spacing.sm)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Brand.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Brand.Spacing.sm)
        .frame(minHeight: Brand.Layout.comfortableTapTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
