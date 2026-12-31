//
//  NotificationsView.swift
//  FXETennis
//
//  What the bell opens. Every row was written server-side by the RPC that
//  caused it (invite_from_pool, cancel_clinic, send_clinic_message, …), so
//  the words are Tara's; this screen lists them, newest first, and marks
//  them read. Opening a row marks just that row; "Mark all read" is the
//  broom.
//
//  Read state lives in the database (`read_at`), not on the device, so the
//  bell agrees across reinstalls and, later, across the web admin.
//
//  A row opens what it is about through NotificationRouter's resolver, the
//  same one a tapped push uses: a clinic, or the clinic behind a
//  registration (an invitation for a player; a cancellation, an accept or a
//  decline for Tara, on her page for that clinic). Until 2026-09-27 only
//  'clinic' rows opened, so a real invitation was marked read and went
//  nowhere (MVP audit item 12). While this list is open it also takes
//  tapped pushes and reloads when one lands.
//

import SwiftUI

struct NotificationsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(SessionStore.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var items: [PlayerNotification] = []
    /// The screen a tapped row (or a tapped push) resolved to; drives navigation.
    @State private var destination: NotificationDestination?
    /// The first load has an answer, good or bad.
    @State private var answered = false
    @State private var error: String?
    /// The last load failed: the list may be old, or empty for no reason.
    @State private var loadFailed = false
    /// The row being looked up; a second tap waits for it.
    @State private var opening: UUID?

    /// Called whenever read state changes so the bell's badge can refresh.
    var onChange: () -> Void = {}

    var body: some View {
        NavigationStack {
            ZStack {
                Brand.surfaceGradient.ignoresSafeArea()

                switch Self.stage(answered: answered, isEmpty: items.isEmpty, failed: error != nil) {
                case .waiting:
                    ScrollView { PlaceholderRows().padding(Brand.Spacing.pageMargin) }
                case .failed:
                    CenteredScroll {
                        VStack(spacing: Brand.Spacing.sm) {
                            errorLine(error ?? "Couldn't load notifications.")
                            TryAgainButton(id: "notifications.retry") { await load() }
                        }
                        .padding(Brand.Spacing.pageMargin)
                    }
                    .refreshable { await load() }
                case .empty:
                    VStack(spacing: Brand.Spacing.sm) {
                        Image(systemName: "bell.slash")
                            .font(.system(size: 40))
                            .foregroundStyle(Brand.disabled)
                        Text("No notifications yet")
                            .brandFont(.body)
                            .foregroundStyle(Brand.textSecondary)
                    }
                    .padding(Brand.Spacing.pageMargin)
                    .accessibilityIdentifier("notifications.empty")
                case .list:
                    VStack(spacing: 0) {
                        // Only while something is unread: a greyed-out button
                        // failed the contrast audit, and a button with nothing to
                        // do has no reason to be there. Above the list, not in it:
                        // at the top of a scroll view the audit measured it against
                        // the bar's hard edge, navy on navy (2026-09-29).
                        if items.contains(where: \.isUnread) {
                            HStack {
                                Spacer()
                                Button("Mark all read") { Task { await markAllRead() } }
                                    .brandFont(.bodyEmphasis)
                                    .foregroundStyle(Brand.navy)
                                    // 44 points tall: Apple's minimum tap target
                                    // (the audit, 2026-09-29, once it left the bar).
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                    .accessibilityIdentifier("notifications.markAllRead")
                            }
                            .padding(.horizontal, Brand.Spacing.pageMargin)
                            .padding(.top, Brand.Spacing.md)
                        }
                        // Above the rows: under fifty of them nobody saw it.
                        if let error {
                            VStack(alignment: .leading, spacing: 0) {
                                errorLine(error)
                                if loadFailed { TryAgainButton(id: "notifications.retry") { await load() } }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Brand.Spacing.pageMargin)
                            .padding(.top, Brand.Spacing.xs)
                        }
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(items) { item in
                                    Button {
                                        Task { await open(item) }
                                    } label: {
                                        row(item)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("notifications.row")
                                    .accessibilityLabel("\(item.isUnread ? "Unread. " : "")\(item.body)")
                                    // Under one of Tara's messages, a way to
                                    // answer it (ReplyToTara). Beside the row,
                                    // not inside it: a button in a button's
                                    // label never gets its own tap.
                                    if item.type == "clinic_message", !isAdmin,
                                       let reply = ReplyToTara.url(replyingTo: item.body) {
                                        Button("Reply to \(Club.coach)") { openURL(reply) }
                                            .brandFont(.subheadline)
                                            .foregroundStyle(Brand.navy)
                                            .frame(minHeight: 44)
                                            .contentShape(Rectangle())
                                            .padding(.leading, 8 + Brand.Spacing.sm)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .accessibilityIdentifier("notifications.reply")
                                    }
                                    if item.id != items.last?.id {
                                        Divider().background(Brand.hairline)
                                    }
                                }
                            }
                            .padding(.horizontal, Brand.Spacing.cardPadding)
                            .background(Brand.surfaceRaised, in: RoundedRectangle(cornerRadius: Brand.Radius.md))
                            .overlay(RoundedRectangle(cornerRadius: Brand.Radius.md).stroke(Brand.hairline))
                            .padding(.horizontal, Brand.Spacing.pageMargin)
                            .padding(.top, Brand.Spacing.xs)
                            .padding(.bottom, Brand.Spacing.pageMargin)
                        }
                        .refreshable { await load() }
                    }
                }
            }
            .crispTopEdge()
            .bannerTitle("Notifications")
            // The page name on the navy banner, not a centred inline title:
            // between Done and Mark all read an inline title is clipped at
            // larger text sizes (audit, 2026-09-28).
            .navigationDestination(item: $destination) { shown in
                NotificationDestinationView(destination: shown)
            }
            // Done alone in the bar, on the trailing edge: with the page name
            // at the leading edge, Done and Mark all read together were
            // folded into a "…" menu, hiding Done (2026-09-29). Mark all
            // read sits over the list instead.
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("notifications.done")
                    .tint(Brand.textOnNavy)
                }
                .onNavy()
            }
        }
        // An invitation accepted here can need the waiver or a card.
        .stepGates()
        .task { await load() }
        // Taps and arrivals while the list is on screen (NotificationRouter).
        .onAppear { router.bellIsOpen = true }
        .onDisappear { router.bellIsOpen = false }
        .onChange(of: router.pendingTap?.token, initial: true) {
            guard let tap = router.take() else { return }
            Task { await openTap(tap) }
        }
        .onChange(of: router.reloads) { Task { await load() } }
    }

    private let router = NotificationRouter.shared
    private var isAdmin: Bool { session.account?.isAdmin == true }

    enum Stage { case waiting, failed, empty, list }

    /// The empty message only after an answer that was empty.
    nonisolated static func stage(answered: Bool, isEmpty: Bool, failed: Bool) -> Stage {
        if !isEmpty { return .list }
        if failed { return .failed }
        return answered ? .empty : .waiting
    }

    private func errorLine(_ text: String) -> some View {
        Text(text)
            .brandFont(.subheadline)
            .foregroundStyle(Brand.Status.canceled.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("notifications.error")
    }

    private func row(_ item: PlayerNotification) -> some View {
        HStack(alignment: .top, spacing: Brand.Spacing.sm) {
            Circle()
                .fill(item.isUnread ? Brand.navy : Color.clear)
                .frame(width: 8, height: 8)
                .padding(.top, 7)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.body)
                    .brandFont(item.isUnread ? .bodyEmphasis : .body)
                    .foregroundStyle(Brand.textPrimary)
                    .multilineTextAlignment(.leading)
                Text(item.createdAt.formatted(.relative(presentation: .named)))
                    .brandFont(.caption)
                    .foregroundStyle(Brand.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Brand.Spacing.sm)
        .contentShape(Rectangle())
    }

    private func load() async {
        do {
            items = try await NotificationRepository.all()
            error = nil
            loadFailed = false
        } catch {
            let failure = RequestFailure(error)
            // Cancelled is not an answer: "No notifications yet" would be a guess.
            guard failure != .cancelled else { return }
            self.error = failure.line ?? "Couldn't load notifications."
            loadFailed = true
        }
        answered = true
    }

    /// Tap: go to what the row is about, then mark it read. A row about a
    /// clinic that has since ended stays a note. No signal says so and
    /// leaves it unread.
    private func open(_ item: PlayerNotification) async {
        guard opening == nil else { return }
        opening = item.id
        defer { opening = nil }
        if let target = NotificationTarget(entityType: item.entityType, entityId: item.entityId) {
            do {
                destination = try await NotificationResolver.live.destination(for: target, isAdmin: isAdmin, type: item.type)
            } catch {
                self.error = RequestFailure(error).line
                return
            }
        }
        guard item.isUnread else { return }
        do {
            try await NotificationRepository.markRead(item.id)
            await load()
            onChange()
        } catch {
            self.error = "That didn't save. Check your connection and try again."
        }
    }

    /// A push tapped while this list is open: it opens here, on this stack,
    /// rather than in a second sheet that iOS would refuse to present. Its
    /// row is marked read once the screen is set, not before.
    private func openTap(_ tap: PushTap) async {
        let shown: NotificationDestination?
        do { shown = try await router.resolve(tap, isAdmin: isAdmin) } catch {
            self.error = RequestFailure(error).line
            return
        }
        if let shown {
            // Already in a page opened from here, or deeper in it: setting a
            // new one does not leave it (seen on the simulator, 2026-12-11).
            // Back to the list first, then open the new one.
            if destination != nil {
                destination = nil
                try? await Task.sleep(for: .milliseconds(700))
            }
            destination = shown
        }
        await router.delivered(tap)
        await load()
        onChange()
    }

    private func markAllRead() async {
        guard let newest = items.first?.createdAt else { return }
        do {
            try await NotificationRepository.markAllRead(upTo: newest)
            await load()
            onChange()
        } catch {
            self.error = "That didn't save. Check your connection and try again."
        }
    }
}
