//
//  NotificationRouter.swift
//  FXETennis
//
//  Where a notification goes when it is tapped, in the bell or on the lock
//  screen. One resolver serves both (MVP audit item 12, 2026-09-27).
//
//  Every notification row names what it is about in two columns, written by
//  the RPC that caused it: entity_type 'clinic' with a clinic id, or
//  'registration' with a registration id (invite_from_pool,
//  respond_to_invitation, cancel_registration). The bell used to open only
//  'clinic', so the row a player most needs to act on, "A spot opened in ...
//  Accept or decline.", was marked read and opened nothing.
//  tests/sql/notification_targets.sql pins that every producer names one of
//  these two, and that each resolves with the recipient's own grants:
//
//    a player  registration -> my_registrations -> clinics_public -> ClinicDetailView
//    a parent  player or registration of their own child -> ChildDetailView
//    Tara      registration -> registrations_admin -> clinics_admin -> AdminClinicDetailView
//    Tara      a parent's program or drop-in request -> AdminClinicsView, Action Needed
//
//  Tara's rows are about other people (a cancellation, an accept, a decline,
//  a late request), so they open her page for that clinic, where she acts on
//  them. A registration is looked up as the caller's own first, so an admin
//  who also plays still lands on her own invitation. Nothing here decides
//  anything: it opens the screen where the person decides.
//

import SwiftUI
import Supabase
import UserNotifications

// MARK: - What a notification is about

/// A notification's entity_type and entity_id, as one of the two kinds the
/// app opens. Anything else is a note with nowhere to go.
enum NotificationTarget: Equatable, Sendable {
    case clinic(UUID)
    case registration(UUID)
    /// A player: Tara's level requests (decision 0048), a parent's program
    /// and drop-in requests (issue #203), her answers and messages about a
    /// child, and her own message to a player from the Players tab.
    case player(UUID)

    init?(entityType: String?, entityId: UUID?) {
        guard let entityId else { return nil }
        switch entityType {
        case "clinic": self = .clinic(entityId)
        case "registration": self = .registration(entityId)
        case "player": self = .player(entityId)
        default: return nil
        }
    }
}

/// Where on her clinic page a notification lands (Tara, 2026-11-23: "when
/// the admin sees a notification, when they click on it have it go directly
/// to the actual notification spot"). From the notification's type; any
/// other type opens the page at the top, as before.
enum AdminClinicFocus: Hashable, Sendable {
    case youreIn, waitlist, lateRequests, canceled

    init?(notificationType type: String?) {
        switch type {
        case "LATE_REQUEST": self = .lateRequests
        // Someone took the spot she offered: they are in You're In! now.
        case "invitation_accepted": self = .youreIn
        // Someone said no: the next one to invite is on the Waitlist.
        case "invitation_declined": self = .waitlist
        case "player_canceled": self = .canceled
        default: return nil
        }
    }
}

/// A tapped push, read from the payload supabase/functions/push/index.ts
/// builds: `notification_id`, `type`, `entity_type` and `entity_id` beside
/// `aps`. A JSON null arrives as NSNull and reads as nil here.
struct PushTap: Equatable, Sendable {
    /// Each tap is its own event, even a second tap on the same push.
    let token = UUID()
    let notificationId: UUID?
    let target: NotificationTarget?
    /// The notification's type, which picks the spot on her page.
    let type: String?
    /// What Tara wrote, all of it, for the kinds that can be longer than a
    /// lock screen shows. The page a tap opens does not always have them: a
    /// child's page shows no messages, and a pro's clinic page showed none
    /// until it had a board (one of her pros, 2026-12-28: "I miss like half
    /// the message").
    let words: String?

    init(userInfo: [AnyHashable: Any]) {
        func uuid(_ key: String) -> UUID? { (userInfo[key] as? String).flatMap(UUID.init(uuidString:)) }
        notificationId = uuid("notification_id")
        type = userInfo["type"] as? String
        words = Self.wordsAreTheMessage(type) ? Self.alertBody(userInfo) : nil
        target = NotificationTarget(entityType: userInfo["entity_type"] as? String, entityId: uuid("entity_id"))
    }

    private static func wordsAreTheMessage(_ type: String?) -> Bool {
        type == "clinic_message" || type == "clinic_canceled"
    }

    /// `aps.alert.body`, or `aps.alert` where it is only text.
    private static func alertBody(_ userInfo: [AnyHashable: Any]) -> String? {
        let alert = (userInfo["aps"] as? [AnyHashable: Any])?["alert"]
        let body = (alert as? [AnyHashable: Any])?["body"] as? String ?? alert as? String
        return body.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }
}

/// The screen a tap opens.
enum NotificationDestination: Identifiable, Hashable {
    case playerClinic(ClinicPublic)
    case adminClinic(ClinicAdmin, focus: AdminClinicFocus? = nil)
    /// Tara's page for one player, where a level request is approved.
    case adminPlayer(PlayerSearchResult)
    /// Tara's Action Needed, where a parent's program or drop-in request is
    /// approved or declined (issue #203).
    case actionNeeded
    /// A parent's page for their own child.
    case child(Child)

    var id: UUID {
        switch self {
        case .playerClinic(let clinic): return clinic.id
        case .adminClinic(let clinic, _): return clinic.id
        case .adminPlayer(let player): return player.id
        case .actionNeeded: return Self.actionNeededId
        case .child(let child): return child.id
        }
    }

    /// Action Needed is one screen, about no single row.
    private static let actionNeededId = UUID()

    private var side: Int {
        switch self {
        case .playerClinic: return 0
        case .adminClinic: return 1
        case .adminPlayer: return 2
        case .actionNeeded: return 3
        case .child: return 4
        }
    }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.side == b.side }
    func hash(into hasher: inout Hasher) { hasher.combine(id); hasher.combine(side) }
}

// MARK: - The one resolver

/// Turns a target into a screen with the caller's own grants. The reads
/// are parameters so the choice of branch is unit-tested without a network
/// (FXETennisTests/NotificationRoutingTests.swift); `.live` is the app's.
struct NotificationResolver: Sendable {
    /// The clinic behind one of the caller's own registrations (my_registrations).
    var myRegistrationClinic: @Sendable (UUID) async throws -> UUID?
    /// The clinic behind anyone's registration; answers only an admin (registrations_admin).
    var rosterRegistrationClinic: @Sendable (UUID) async throws -> UUID?
    /// A clinic as a player sees it; nil once it has ended (clinics_public).
    var publicClinic: @Sendable (UUID) async throws -> ClinicPublic?
    /// A clinic as Tara sees it (clinics_admin).
    var adminClinic: @Sendable (UUID) async throws -> ClinicAdmin?
    /// A player as Tara's Players tab lists them; answers only an admin.
    var adminPlayer: @Sendable (UUID) async throws -> PlayerSearchResult? = { _ in nil }
    /// The caller's own child, by player id (my_children).
    var myChild: @Sendable (UUID) async throws -> Child? = { _ in nil }
    /// The caller's own child a registration is for: my_registrations lists
    /// adults only (junior_clinics_for_child).
    var childRegistered: @Sendable (UUID) async throws -> Child? = { _ in nil }

    /// Nil when there is nothing to open. Throws only when the server could
    /// not be asked, so no signal is never read as "nothing there".
    /// `type` is the notification's type: it picks the spot on Tara's page.
    func destination(for target: NotificationTarget, isAdmin: Bool, type: String? = nil) async throws -> NotificationDestination? {
        switch target {
        // A parent's request about a child: answered in Action Needed, not
        // on the child's page, which holds only level requests.
        case .player where type == "program_request" || type == "dropin_request" || type == "signup_request":
            return isAdmin ? .actionNeeded : nil

        case .player(let id):
            // A level request opens the player's page, where she approves
            // or declines it. Otherwise it is about the caller's child, or it
            // is Tara's message to the caller, which is a note.
            if isAdmin, let player = try await Self.answer({ try await adminPlayer(id) }) { return .adminPlayer(player) }
            return try await Self.answer { try await myChild(id) }.map { .child($0) }

        case .clinic(let id):
            if isAdmin {
                return try await Self.answer { try await adminClinic(id) }
                    .map { .adminClinic($0, focus: AdminClinicFocus(notificationType: type)) }
            }
            return try await Self.answer { try await publicClinic(id) }.map { .playerClinic($0) }

        case .registration(let id):
            // The caller's own first: an invitation, an answer, a cancellation.
            if let clinicId = try await Self.answer({ try await myRegistrationClinic(id) }) {
                return try await Self.answer { try await publicClinic(clinicId) }.map { .playerClinic($0) }
            }
            // Someone else's registration only ever reaches an admin. A
            // player never asks the roster; it would answer nothing anyway.
            if isAdmin, let clinicId = try await Self.answer({ try await rosterRegistrationClinic(id) }) {
                return try await Self.answer { try await adminClinic(clinicId) }
                    .map { .adminClinic($0, focus: AdminClinicFocus(notificationType: type)) }
            }
            return try await Self.answer { try await childRegistered(id) }.map { .child($0) }
        }
    }

    /// A refusal is an answer (nothing there for this caller); no signal is not.
    private static func answer<T>(_ read: () async throws -> T?) async throws -> T? {
        do { return try await read() } catch {
            let failure = RequestFailure(error)
            if failure.isNoAnswer || failure == .cancelled { throw error }
            return nil
        }
    }
}

extension NotificationResolver {
    static let live = NotificationResolver(
        myRegistrationClinic: { try await RegistrationRepository.myRegistrationClinicId($0) },
        rosterRegistrationClinic: { try await AdminRepository.rosterRegistrationClinicId($0) },
        publicClinic: { try await ClinicRepository.clinic(id: $0) },
        adminClinic: { try await AdminRepository.clinic($0) },
        adminPlayer: { try await AdminRepository.adminPlayer(id: $0) },
        myChild: { id in try await JuniorsRepository.myChildren().first { $0.id == id } },
        childRegistered: { registration in
            for child in try await JuniorsRepository.myChildren() {
                if try await JuniorsRepository.clinics(child: child.id).contains(where: { $0.registrationId == registration }) {
                    return child
                }
            }
            return nil
        }
    )
}

// MARK: - The reads it needs

private struct ClinicIdRow: Decodable {
    let clinicId: UUID
    enum CodingKeys: String, CodingKey { case clinicId = "clinic_id" }
}

extension RegistrationRepository {
    /// The clinic of one of MY registrations, or nil when it is not mine:
    /// my_registrations is scoped by owns_player, admins included.
    static func myRegistrationClinicId(_ id: UUID) async throws -> UUID? {
        let rows: [ClinicIdRow] = try await supabase
            .from("my_registrations")
            .select("clinic_id")
            .eq("id", value: id)
            .execute()
            .value
        return rows.first?.clinicId
    }
}

extension AdminRepository {
    /// The clinic of any registration, for Tara. Zero rows to a non-admin.
    static func rosterRegistrationClinicId(_ id: UUID) async throws -> UUID? {
        let rows: [ClinicIdRow] = try await supabase
            .from("registrations_admin")
            .select("clinic_id")
            .eq("id", value: id)
            .execute()
            .value
        return rows.first?.clinicId
    }

    /// One player as the Players tab lists them, for a level request's tap.
    /// search_players takes a name, not an id: the level request names the
    /// player (admin_level_approvals), and the search by that name is
    /// narrowed to this id. Admin only on the server (both functions).
    static func adminPlayer(id: UUID) async throws -> PlayerSearchResult? {
        guard let ask = try await levelApprovals().first(where: { $0.playerId == id }) else { return nil }
        return try await searchPlayers(ask.name, includeInactive: true).first { $0.id == id }
    }
}

// MARK: - Shared state between the push delegate and the screens

@MainActor
@Observable
final class NotificationRouter {
    static let shared = NotificationRouter()
    private init() {}

    /// A tapped push no screen has opened yet. Set by PushAppDelegate; taken
    /// by the bell if its list is on screen, otherwise shown by the sheet at
    /// the root (pushTapRouting), which leaves it here until its screen has
    /// actually appeared. Waits through launch and sign-in.
    private(set) var pendingTap: PushTap?
    /// Someone is signed in (SessionStore.phase). A push that lands while
    /// nobody is shows no banner.
    var signedIn = false
    /// Moves when a push lands while the app is open, when a tapped push
    /// changes what is unread, and when someone answers from a notification's
    /// screen. Home, the bell and Manage reload on it.
    private(set) var reloads = 0
    /// The bell's list is on screen. It opens taps itself then, because a
    /// second sheet cannot be presented over it.
    var bellIsOpen = false

    func tapped(_ tap: PushTap) { pendingTap = tap }

    /// What the root does with a tapped push once its lookup has returned.
    enum TapStep: Equatable, Sendable {
        case present        // show it now
        case wait           // another sheet or alert is up; iOS would refuse a second one
        case leaveForBell   // the bell opened meanwhile; it takes the tap
        case drop           // taken elsewhere, or cleared at sign-out
        case openList       // nothing to open (a note, or a clinic that has ended): the bell's list has the words
        case sayUnreachable // no signal: say so and offer it again
    }

    /// What the lookup came back with.
    enum Lookup: Equatable, Sendable { case screen, nothing, unreachable }

    /// Review, 2026-09-27: the root used to take the tap, mark it read, look
    /// it up and then present, and iOS refuses a sheet while another is up
    /// (the waiver, the card step, a confirmation), so the tap was lost and
    /// already read. Now it waits, re-checks the bell after the lookup, and
    /// is marked read only once its screen appears (`delivered`).
    nonisolated static func step(tapStillPending: Bool, bellIsOpen: Bool,
                                 somethingPresented: Bool, found: Lookup) -> TapStep {
        guard tapStillPending else { return .drop }
        if bellIsOpen { return .leaveForBell }
        if somethingPresented { return .wait }
        switch found {
        case .screen: return .present
        case .nothing: return .openList
        case .unreachable: return .sayUnreachable
        }
    }

    /// A push landing while the app is open: a banner only while someone is
    /// signed in (PushAppDelegate.willPresent).
    nonisolated static func presentationOptions(signedIn: Bool) -> UNNotificationPresentationOptions {
        signedIn ? [.banner, .list, .sound] : []
    }

    func take() -> PushTap? {
        let tap = pendingTap
        pendingTap = nil
        return tap
    }

    func requestReload() { reloads &+= 1 }

    /// Sign-out: a tap meant for this account must not open for the next one.
    func reset() { pendingTap = nil }

    /// The screen a tapped push names, looked up with the caller's grants.
    /// Marks nothing read: that waits until the screen is shown.
    func resolve(_ tap: PushTap, isAdmin: Bool) async throws -> NotificationDestination? {
        guard let target = tap.target else { return nil }
        return try await NotificationResolver.live.destination(for: target, isAdmin: isAdmin, type: tap.type)
    }

    /// The tap's screen is on screen, or it had none to open: it is no longer
    /// pending, its row is read, and the icon and Home follow.
    func delivered(_ tap: PushTap) async {
        if pendingTap?.token == tap.token { pendingTap = nil }
        if let id = tap.notificationId { try? await NotificationRepository.markRead(id) }
        await PushRegistrar.shared.syncBadge()
        requestReload()
    }
}

// MARK: - The screens

/// What a resolved notification shows: the player's clinic page, or Tara's.
/// Used by the bell (pushed on its stack) and by a tapped push (in a sheet).
struct NotificationDestinationView: View {
    @Environment(SessionStore.self) private var session
    let destination: NotificationDestination

    var body: some View {
        switch destination {
        case .playerClinic(let clinic):
            ClinicDetailView(clinic: clinic, isMember: session.activePlayer?.isMember ?? false,
                             onChanged: { @MainActor in NotificationRouter.shared.requestReload() })
        case .adminClinic(let clinic, let focus):
            AdminClinicDetailView(clinic: clinic, focus: focus,
                                  onChanged: { @MainActor in NotificationRouter.shared.requestReload() })
        case .adminPlayer(let player):
            PlayerAdminDetailView(player: player,
                                  onChange: { NotificationRouter.shared.requestReload() })
        case .actionNeeded:
            AdminClinicsView(inTab: false)
                .onDisappear { NotificationRouter.shared.requestReload() }
        case .child(let child):
            OwnChildPage(childId: child.id)
        }
    }
}

/// A child's page opened on its own, not from My Children.
struct OwnChildPage: View {
    let childId: UUID
    @State private var model = JuniorsModel()

    var body: some View {
        ChildDetailView(model: model, childId: childId)
            .task { if !model.loaded { await model.load() } }
    }
}

/// A tapped push's screen, with the words that were tapped. One value, so the
/// sheet never opens with the last tap's words.
private struct TappedScreen: Identifiable {
    let destination: NotificationDestination
    let words: String?
    var id: UUID { destination.id }
}

/// The whole of a tapped message, above the page it opened: as tall as its
/// words up to `tallest`, and scrolling past that, so at the largest text
/// sizes the page below is still reachable.
struct TappedWords: View {
    static let tallest: CGFloat = 260
    let words: String
    @State private var height: CGFloat = 44

    var body: some View {
        ScrollView {
            text.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, Self.tallest))
        .background(Brand.surfaceRaised)
        .overlay(alignment: .bottom) { Divider().background(Brand.hairline) }
    }

    private var text: some View {
        Text(words)
            .brandFont(.body)
            .foregroundStyle(Brand.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Brand.Spacing.pageMargin)
            .padding(.vertical, Brand.Spacing.sm)
            .accessibilityIdentifier("push.words")
    }
}

/// Opens a tapped push over whatever is showing, once signed in. Applied in
/// RootView; the bell handles taps itself while its list is open.
///
/// The tap stays pending in the router until its screen has appeared
/// (review, 2026-09-27). While another sheet or alert is up, iOS refuses a
/// second presentation, so this waits and looks again every 0.7 seconds; if
/// the bell opens meanwhile, the bell takes it. Nothing is marked read until
/// the sheet's content appears.
private struct PushTapRouting: ViewModifier {
    @Environment(SessionStore.self) private var session
    @State private var destination: TappedScreen?
    /// The tap whose screen `destination` holds, until that screen appears.
    @State private var showing: PushTap?
    /// Nothing to open for this tap: the bell's list, which takes the tap.
    @State private var listOpen = false
    @State private var unreachable = false
    /// The page in the sheet holds an unsaved note.
    @State private var unsaved = false
    /// Moves on Try again.
    @State private var attempt = 0
    private let router = NotificationRouter.shared

    private struct Trigger: Equatable {
        let tap: UUID?
        let bellIsOpen: Bool
        let attempt: Int
    }

    func body(content: Content) -> some View {
        content
            // Keyed on the pending tap: `delivered` clears it, which ends this
            // task; the bell opening restarts it, and it steps aside.
            .task(id: Trigger(tap: router.pendingTap?.token, bellIsOpen: router.bellIsOpen, attempt: attempt)) {
                guard !router.bellIsOpen, let tap = router.pendingTap else { return }
                var screen: NotificationDestination?
                var found = NotificationRouter.Lookup.nothing
                do {
                    screen = try await router.resolve(tap, isAdmin: session.account?.isAdmin == true)
                    if screen != nil { found = .screen }
                } catch {
                    found = .unreachable
                }
                while !Task.isCancelled {
                    let step = NotificationRouter.step(
                        tapStillPending: router.pendingTap?.token == tap.token,
                        bellIsOpen: router.bellIsOpen,
                        somethingPresented: Self.somethingIsPresented,
                        found: found)
                    switch step {
                    case .drop, .leaveForBell:
                        return
                    case .openList:
                        listOpen = true
                        return
                    case .sayUnreachable:
                        unreachable = true
                        return
                    case .present:
                        if destination == nil {
                            showing = tap
                            destination = screen.map { TappedScreen(destination: $0, words: tap.words) }
                        } else {
                            // An earlier attempt iOS refused: clear it, then
                            // present again on the next look.
                            destination = nil
                        }
                    case .wait:
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(700))
                }
            }
            .sheet(item: $destination) { shown in
                NavigationStack {
                    NotificationDestinationView(destination: shown.destination)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if let words = shown.words { TappedWords(words: words) }
                        }
                        .onPreferenceChange(UnsavedKey.self) { unsaved = $0 }
                        .toolbar {
                            // While a note is unsaved the page shows its own
                            // Back here, which asks first (UnsavedGuard).
                            if !unsaved {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Done") { destination = nil }
                                        .accessibilityIdentifier("push.done")
                                    .tint(Brand.textOnNavy)
                                }
                                .onNavy()
                            }
                        }
                }
                .stepGates()
                .onAppear {
                    guard let tap = showing else { return }
                    showing = nil
                    Task { await router.delivered(tap) }
                }
            }
            .sheet(isPresented: $listOpen) { NotificationsView() }
            .alert("Couldn't reach the server. Check your connection.", isPresented: $unreachable) {
                Button("Try again") { attempt += 1 }
                // Still unread in the bell.
                Button("Close", role: .cancel) { _ = router.take() }
            }
    }

    /// Whether the key window already presents something (a sheet, a
    /// confirmation, Stripe's card sheet, this modifier's own sheet).
    private static var somethingIsPresented: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
    }
}

extension View {
    /// Tapped pushes open their clinic in a sheet (decision 0008, client half).
    func pushTapRouting() -> some View { modifier(PushTapRouting()) }
}
