//
//  ClinicsView.swift
//  FXETennis
//
//  Browse clinics a month ahead. A clinic that is not open yet shows
//  "Registration opens ..." instead of a Register button (Tara, 2026-08-02:
//  players should see the month ahead even before they can register).
//

import SwiftUI

@MainActor
@Observable
final class ClinicsViewModel {
    var clinics: [ClinicPublic] = []
    var myRegistrationsByClinic: [UUID: MyRegistration] = [:]
    var loading = false
    var loadError: String?
    /// A load has finished, with an answer or a failure. Until then an empty
    /// list means "not asked yet", not "none" (review, 2026-09-27: Home said
    /// "No clinics currently open for registration" while the first load ran).
    var hasLoaded = false
    private var loads = LatestLoad<Part>()
    private enum Part { case list }
    private let reads: Reads

    /// The list's reads, so a test can answer them without a network.
    struct Reads {
        var clinics: @MainActor () async throws -> [ClinicPublic] = { try await ClinicRepository.upcoming() }
        var registrations: @MainActor () async throws -> [MyRegistration] = { try await RegistrationRepository.mine() }
        var beyond: @MainActor () async throws -> [ClinicPublic] = { try await ClinicRepository.beyondHorizon() }
        var user: @MainActor () -> UUID? = { SnapshotStore.currentUserId }
        var store = SnapshotStore.shared
    }

    init(reads: Reads = Reads()) { self.reads = reads }

    /// Both lists land together or not at all: a half-applied load showed new
    /// clinics beside old registrations. A failure keeps what was shown and
    /// says why; no signal reads as no signal, not as "no clinics" (MVP audit
    /// item 9).
    func load() async {
        // Instant open: the last good answer for this person, shown while the
        // real one loads (Snapshot.swift). Only into an empty model, so a
        // screen already showing fresh data never steps back.
        if clinics.isEmpty, !hasLoaded, let cached = Self.cachedForCurrentUser() {
            clinics = cached.clinics
            myRegistrationsByClinic = cached.registrations
            hasLoaded = true
        }
        loading = true; loadError = nil
        let mine = loads.start()
        let reads = reads
        let asker = reads.user()
        do {
            async let clinics = reads.clinics()
            async let regs = reads.registrations()
            let (fetchedClinics, fetchedRegs) = try await (clinics, regs)
            let live = fetchedRegs.filter { $0.status != .canceled }
            // A clinic the player holds a spot in stays on their screens even
            // past the list's five-week edge: Tara can place anyone early, and
            // an invitation can be for a clinic weeks out. Found 2026-09-28,
            // when Home listed one of Maria's two You're In! clinics.
            let beyond = Self.heldBeyondList(fetchedClinics, held: live.map(\.clinicId))
            // By date, not by id: the id list grew with every finished clinic
            // (audit 2026-10-12). `beyond` still decides whether to ask at all.
            let wanted = Set(beyond)
            let extra = beyond.isEmpty ? [] : try await reads.beyond().filter { wanted.contains($0.id) }
            guard loads.take(mine, .list, ()) != nil else { return }
            self.clinics = Self.merged(fetchedClinics, extra)
            self.myRegistrationsByClinic = Dictionary(
                live.map { ($0.clinicId, $0) }, uniquingKeysWith: { a, _ in a }
            )
            hasLoaded = true
            if !loads.isBehind(.list) { loadError = nil }
            // Kept for whoever asked: by now someone else may be signed in.
            if let asker, asker == reads.user() {
                let (shown, held) = (self.clinics, live)
                reads.store.update(for: asker) { $0.clinics = shown; $0.registrations = held }
            }
        } catch {
            let failure = RequestFailure(error)
            if failure != .cancelled {
                guard loads.fail(mine, .list) else { return }
                loadError = failure.line ?? "Couldn't load clinics."
                hasLoaded = true
            }
        }
        loading = false
    }

    /// The signed-in person's last list, minus clinics that have ended since.
    private static func cachedForCurrentUser(now: Date = .now)
        -> (clinics: [ClinicPublic], registrations: [UUID: MyRegistration])? {
        guard let userId = SnapshotStore.currentUserId,
              let snapshot = SnapshotStore.shared.load(for: userId)
        else { return nil }
        return cached(snapshot, now: now)
    }

    /// Nil when every clinic in it has ended: an empty list shown as loaded
    /// would say "No clinics" while the first load is still running.
    nonisolated static func cached(_ snapshot: Snapshot, now: Date)
        -> (clinics: [ClinicPublic], registrations: [UUID: MyRegistration])? {
        let ahead = snapshot.clinicsStillAhead(at: now)
        guard !ahead.isEmpty else { return nil }
        return (ahead, Dictionary(snapshot.registrations.map { ($0.clinicId, $0) }, uniquingKeysWith: { a, _ in a }))
    }

    /// The held clinics the list did not bring back, in a stable order.
    nonisolated static func heldBeyondList(_ listed: [ClinicPublic], held: [UUID]) -> [UUID] {
        let have = Set(listed.map(\.id))
        var seen = Set<UUID>()
        return held.filter { !have.contains($0) && seen.insert($0).inserted }
    }

    /// One list, soonest first, each clinic once.
    nonisolated static func merged(_ listed: [ClinicPublic], _ extra: [ClinicPublic]) -> [ClinicPublic] {
        var seen = Set<UUID>()
        return (listed + extra)
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.startsAt < $1.startsAt }
    }
}

struct ClinicsView: View {
    @Environment(SessionStore.self) private var session
    @State private var model = ClinicsViewModel()
    /// The clinic whose "?" was tapped. `nil` means no sheet.
    @State private var explaining: ClinicPublic?

    private var isMember: Bool { session.activePlayer?.isMember ?? false }

    /// Pushed from Home or My Clinics, the screen already sits in their
    /// stack; a second NavigationStack drew two bars (audit 2026-10-12).
    var embedded = false

    init(embedded: Bool = false) { self.embedded = embedded }

    var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    private var content: some View {
        ZStack {
            CourtBackdrop()
            Group {
                if model.loading && model.clinics.isEmpty {
                    ScrollView { PlaceholderClinicCards().padding(Brand.Spacing.pageMargin) }
                        .scrollDisabled(true)
                } else if let err = model.loadError, model.clinics.isEmpty {
                    emptyState(err, retry: true)
                } else if model.clinics.isEmpty {
                    emptyState("No clinics scheduled yet.")
                } else {
                    list
                }
            }
        }
        .crispTopEdge()
        .bannerTitle("Clinics")
        .task { await model.load() }
        // A "Remind me" moves or goes with what this list says (RegistrationReminders).
        .reconcilesReminders(clinics: model.clinics, registered: Set(model.myRegistrationsByClinic.keys),
                             isMember: isMember)
        .refreshable { await model.load() }
        .reloadOnForeground { await model.load() }
        .sheet(item: $explaining) { clinic in
            ClinicExplainerSheet(clinic: clinic)
        }
    }

    /// Grouped by service week so the list reads the way Tara publishes it:
    /// this week's clinics, then next week's, then the rest. The week is the
    /// unit registration opens in (decision 0001), so it is the natural fold.
    private var weeks: [(start: Date, items: [ClinicPublic])] {
        ServiceWeek.grouped(model.clinics, startsAt: \.startsAt)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Brand.Spacing.md) {
                // Shown over a list the last load did not refresh (no signal,
                // or the snapshot from the last launch): what is below may be
                // old. Home says it the same way.
                if let err = model.loadError {
                    Text(err)
                        .brandFont(.subheadline)
                        .foregroundStyle(Brand.Status.canceled.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("clinics.loadError")
                }
                ForEach(weeks, id: \.start) { week in
                    Text(ServiceWeek.label(forWeekStarting: week.start).uppercased())
                        .brandFont(.chip)
                        .foregroundStyle(Brand.textSecondary)
                        .padding(.top, week.start == weeks.first?.start ? 0 : Brand.Spacing.sm)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("clinics.week")

                ForEach(week.items) { clinic in
                    // The "?" is a SIBLING of the NavigationLink, not a child.
                    // A Button placed inside a NavigationLink's label does not
                    // reliably receive taps: the link swallows them, so the
                    // explainer would look tappable and simply navigate. An
                    // overlay keeps two independent targets on one row.
                    //
                    // Bottom-trailing rather than beside the name, because the
                    // card's top-trailing corner already belongs to the status
                    // chip and two controls in one corner is a mis-tap waiting
                    // to happen on a court.
                    ZStack(alignment: .bottomTrailing) {
                        NavigationLink {
                            ClinicDetailView(clinic: clinic, isMember: isMember,
                                             registration: model.myRegistrationsByClinic[clinic.id],
                                             onChanged: { await model.load() })
                        } label: {
                            ClinicCard(
                                clinic: clinic,
                                registration: model.myRegistrationsByClinic[clinic.id],
                                isMember: isMember
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("clinic.card")

                        ExplainerButton(label: "What is \(clinic.name)?") {
                            explaining = clinic
                        }
                        .padding(.trailing, Brand.Spacing.xxs)
                        .padding(.bottom, Brand.Spacing.xxs)
                    }
                }
                }
            }
            .padding(Brand.Spacing.pageMargin)
        }
    }

    private func emptyState(_ text: String, retry: Bool = false) -> some View {
        CenteredScroll {
            VStack(spacing: Brand.Spacing.sm) {
                Image(systemName: "figure.tennis")
                    .font(.system(size: 40))
                    .foregroundStyle(Brand.disabled)
                Text(text)
                    .brandFont(.body)
                    .foregroundStyle(Brand.textSecondary)
                    .multilineTextAlignment(.center)
                if retry { TryAgainButton(id: "clinics.retry") { await model.load() } }
            }
            .padding(Brand.Spacing.pageMargin)
        }
    }
}

/// An empty or failed screen, centered, that still pulls to refresh:
/// `.refreshable` needs something that scrolls.
struct CenteredScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { geo in
            ScrollView { content.frame(maxWidth: .infinity, minHeight: geo.size.height) }
        }
    }
}

extension DynamicTypeSize {
    /// Side by side, or one under the other at the accessibility text sizes,
    /// where a chip or a second button leaves the first a sliver.
    func rowOrStack<Content: View>(spacing: CGFloat, @ViewBuilder _ content: () -> Content) -> some View {
        let layout = isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
                                         : AnyLayout(HStackLayout(alignment: .center, spacing: spacing))
        return layout { content() }
    }
}

/// "Try again" under a screen's failed load.
struct TryAgainButton: View {
    let id: String
    let action: () async -> Void
    var body: some View {
        Button("Try again") { Task { await action() } }
            .brandFont(.button)
            .foregroundStyle(Brand.navy)
            .frame(minHeight: Brand.Layout.minTapTarget)
            .accessibilityIdentifier(id)
    }
}

/// One clinic, as a player sees it. No capacity, no counts, no location.
struct ClinicCard: View {
    let clinic: ClinicPublic
    let registration: MyRegistration?
    let isMember: Bool
    /// At the accessibility text sizes the name and the chip stack instead of
    /// sharing one row, where the chip left the name a sliver of width.
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Brand.Spacing.sm) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                    name
                    chip
                }
            } else {
                // Side by side only when both fit whole; otherwise the chip
                // goes under the name. On iOS 17 at the larger text sizes the
                // name was squeezed beside a "Response Needed" chip and
                // clipped (accessibility audit, iPhone 15, 2026-10-01).
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top) {
                        name.fixedSize()
                        Spacer(minLength: Brand.Spacing.xs)
                        chip.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: Brand.Spacing.xs) {
                        name.fixedSize(horizontal: false, vertical: true)
                        chip
                    }
                }
            }

            Label(dateLine, systemImage: "calendar")
                .brandFont(.subheadline)
                .foregroundStyle(Brand.textSecondary)

            if let price = clinic.priceCents(forMember: isMember) {
                Label("\(durationLine), \(price.centsAsPrice)", systemImage: "tennisball")
                    .brandFont(.subheadline)
                    .foregroundStyle(Brand.textSecondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("clinic.price")
            }

            if registration == nil && !clinic.isCanceled {
                // Redrawn at the opening, so "Registration open" appears on
                // the second without a pull (MVP audit item 8).
                TimelineView(.explicit(RedrawSchedule.at(clinic.upcomingMoments(isMember: isMember)))) { _ in
                    openLine(now: Date())
                }
            }
        }
        .padding(Brand.Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.lg))
        .overlay(RoundedRectangle(cornerRadius: Brand.Radius.lg).stroke(Brand.hairline))
        .opacity(clinic.isCanceled ? 0.6 : 1)
        // The chip changes over 0.35 s when a reload moves it (StatusChipMotion).
        .animatesStatusChip(registration?.status)
    }

    private var name: some View {
        Text(clinic.name)
            .brandFont(.headline)
            .foregroundStyle(Brand.navy)
            .accessibilityIdentifier("clinicCard.name")
    }

    /// A clinic Tara canceled reads Canceled whatever the player held: a green
    /// You're In! on a canceled clinic said the opposite of the banner (audit
    /// 2026-10-12).
    @ViewBuilder private var chip: some View {
        if clinic.isCanceled {
            StatusChip(.canceled)
        } else if let status = registration?.status.display {
            StatusChip(status)
                .statusChipMotion()
        }
    }

    /// The same decision as the clinic page (ClinicPublic.door): "open"
    /// only while Register would work, so not after the close or the start
    /// (review, 2026-09-27: the card said open all the way to the start).
    @ViewBuilder private func openLine(now: Date) -> some View {
        switch clinic.door(isMember: isMember, now: now) {
        case .register:
            Text("Registration open")
                .brandFont(.caption)
                .foregroundStyle(Brand.Status.youreIn.ink)
        case .opens(let openMoment):
            Text("Registration opens \(openMoment.formatted(.dateTime.month(.abbreviated).day()))")
                .brandFont(.caption)
                .foregroundStyle(Brand.textSecondary)
        case .askTara, .none:
            EmptyView()
        }
    }

    private var dateLine: String {
        clinic.startsAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        + " at "
        + clinic.startsAt.formatted(.dateTime.hour().minute())
    }
    private var durationLine: String {
        if let d = clinic.durationMinutes { return "\(d) min" }
        return "Clinic"
    }
}
