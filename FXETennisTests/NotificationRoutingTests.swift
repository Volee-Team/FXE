//
//  NotificationRoutingTests.swift
//  FXETennisTests
//
//  Where a tapped notification goes (MVP audit item 12). Expected values from
//  the rule, not the code:
//
//    'clinic'        opens that clinic: the player's page, or Tara's page
//    'registration'  opens the clinic behind it: the caller's own
//                    registration first (my_registrations), and only an
//                    admin falls back to the roster (registrations_admin)
//    anything else, or no id: stays a note
//
//  The push payload is the one supabase/functions/push/index.ts:73-79 builds,
//  typed out here as JSON so a change on either side shows up as a failure.
//

import SwiftUI
import XCTest
import Supabase
import UserNotifications
@testable import FXETennis

final class NotificationRoutingTests: XCTestCase {

    private let clinicId = UUID(uuidString: "d0000000-0000-0000-0000-000000000005")!
    private let registrationId = UUID(uuidString: "e0000000-0000-0000-0000-000000000001")!
    private let notificationId = UUID(uuidString: "f0000000-0000-0000-0000-000000000001")!

    // MARK: - the payload

    private func userInfo(_ json: String) -> [AnyHashable: Any] {
        let object = try? JSONSerialization.jsonObject(with: Data(json.utf8))
        return (object as? [String: Any]) ?? [:]
    }

    func testTheInvitationPayloadNamesItsRegistration() {
        let tap = PushTap(userInfo: userInfo("""
        {"aps": {"alert": {"body": "A spot opened in Evening Coed (Mon Oct 5, 6:00 PM). Accept or decline."}, "sound": "default", "badge": 2},
         "notification_id": "f0000000-0000-0000-0000-000000000001",
         "type": "invitation_received",
         "entity_type": "registration",
         "entity_id": "e0000000-0000-0000-0000-000000000001"}
        """))
        XCTAssertEqual(tap.notificationId, notificationId)
        XCTAssertEqual(tap.target, .registration(registrationId))
    }

    func testAClinicPayloadNamesItsClinic() {
        let tap = PushTap(userInfo: userInfo("""
        {"aps": {"alert": {"body": "Courts are wet."}, "sound": "default", "badge": 1},
         "notification_id": "f0000000-0000-0000-0000-000000000001",
         "type": "clinic_message", "entity_type": "clinic",
         "entity_id": "d0000000-0000-0000-0000-000000000005"}
        """))
        XCTAssertEqual(tap.target, .clinic(clinicId))
    }

    /// A pro, 2026-12-28: "when the messages are long and I click on them they
    /// don't pop up anywhere". The page a tap opens shows a pro and a parent
    /// no messages, so the tap brings its words.
    func testAMessageOrACancellationBringsItsWholeText() {
        let long = String(repeating: "Courts are wet, we start late. ", count: 14)
        for type in ["clinic_message", "clinic_canceled"] {
            XCTAssertEqual(PushTap(userInfo: ["type": type, "aps": ["alert": ["body": long]]]).words, long, type)
            XCTAssertEqual(PushTap(userInfo: ["type": type, "aps": ["alert": long]]).words, long, type)
            XCTAssertNil(PushTap(userInfo: ["type": type, "aps": ["alert": ["body": "  "]]]).words, type)
            XCTAssertNil(PushTap(userInfo: ["type": type]).words, type)
        }
        XCTAssertNil(PushTap(userInfo: ["type": "invitation_received", "aps": ["alert": ["body": "x"]]]).words,
                     "Its page has the invitation")
    }

    /// Above the page: a short message takes its own height, a long one at the
    /// largest text stops at `tallest` and scrolls, so the page stays reachable.
    @MainActor func testTheTappedWordsNeverCoverThePage() throws {
        func shown(_ words: String, _ size: DynamicTypeSize) throws -> UIScrollView {
            let host = UIHostingController(rootView: VStack(spacing: 0) { TappedWords(words: words); Spacer() }.dynamicTypeSize(size))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
            window.rootViewController = host
            window.isHidden = false
            for _ in 0..<10 { window.layoutIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            func find(_ v: UIView) -> UIScrollView? { v as? UIScrollView ?? v.subviews.lazy.compactMap(find).first }
            return try XCTUnwrap(find(host.view))
        }
        // The scroll view also runs up behind the status bar: not that part.
        func seen(_ s: UIScrollView) -> CGFloat { s.bounds.inset(by: s.adjustedContentInset).height }
        let short = try shown("Courts are wet.", .large)
        XCTAssertLessThan(seen(short), 80)
        XCTAssertEqual(seen(short), short.contentSize.height, accuracy: 1, "All of a short message shows")
        for size in [DynamicTypeSize.large, .accessibility5] {
            let long = try shown(String(repeating: "Courts are wet, we start late. ", count: 40), size)
            XCTAssertEqual(seen(long), TappedWords.tallest, accuracy: 1, "\(size)")
            XCTAssertGreaterThan(long.contentSize.height, seen(long), "\(size): the rest is a scroll away")
        }
    }

    /// A row with no entity sends JSON nulls; the tap still names its row so
    /// it can be marked read, and opens nothing.
    func testNullsAreANoteNotACrash() {
        let tap = PushTap(userInfo: userInfo("""
        {"aps": {"alert": {"body": "x"}}, "notification_id": "f0000000-0000-0000-0000-000000000001",
         "type": "push_test", "entity_type": null, "entity_id": null}
        """))
        XCTAssertEqual(tap.notificationId, notificationId)
        XCTAssertNil(tap.target)
    }

    func testAnEntityTheAppDoesNotKnowIsANote() {
        XCTAssertNil(NotificationTarget(entityType: "payment", entityId: registrationId))
        XCTAssertNil(NotificationTarget(entityType: "registration", entityId: nil))
        XCTAssertNil(NotificationTarget(entityType: nil, entityId: registrationId))
    }

    /// The file the lead pushes to the simulator parses to the seeded row.
    /// Skipped where the test process cannot read the repository.
    func testTheSimctlPayloadFileIsTheSeededInvitation() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tests/push/simctl-invitation.apns")
        guard let data = try? Data(contentsOf: file),
              let info = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw XCTSkip("tests/push/simctl-invitation.apns is not readable from here")
        }
        let tap = PushTap(userInfo: info)
        XCTAssertEqual(tap.notificationId, notificationId)
        XCTAssertEqual(tap.target, .registration(registrationId))
    }

    // MARK: - the resolver

    /// Records which reads a resolution made, so a test can assert a player
    /// never asks the admin views.
    private final class Reads: @unchecked Sendable {
        var mine = 0, roster = 0, publicClinic = 0, adminClinic = 0
    }

    private func clinicPublic() -> ClinicPublic {
        let starts = Date(timeIntervalSince1970: 1_790_000_000)
        return ClinicPublic(id: clinicId, name: "Evening Coed", audience: "coed", category: "Clinic",
                            description: nil, startsAt: starts, endsAt: starts.addingTimeInterval(3600),
                            memberOpensAt: nil, publicOpensAt: nil, closesAt: nil, status: "published",
                            canceledAt: nil, memberPriceCents: 1800, nonmemberPriceCents: 2300,
                            durationMinutes: 60)
    }

    private func clinicAdmin() -> ClinicAdmin {
        let starts = Date(timeIntervalSince1970: 1_790_000_000)
        return ClinicAdmin(id: clinicId, name: "Evening Coed", audience: "coed", category: "Clinic",
                           startsAt: starts, endsAt: starts.addingTimeInterval(3600), status: "published",
                           internalCapacity: 8, memberPriceCents: 1800, nonmemberPriceCents: 2300)
    }

    /// `mine` / `roster`: what my_registrations and registrations_admin answer
    /// for the registration id. `ended`: clinics_public has dropped the clinic.
    private func resolver(mine: UUID?, roster: UUID?, ended: Bool = false, reads: Reads) -> NotificationResolver {
        let pub = clinicPublic(), adm = clinicAdmin(), known = clinicId
        return NotificationResolver(
            myRegistrationClinic: { _ in reads.mine += 1; return mine },
            rosterRegistrationClinic: { _ in reads.roster += 1; return roster },
            publicClinic: { id in reads.publicClinic += 1; return (id == known && !ended) ? pub : nil },
            adminClinic: { id in reads.adminClinic += 1; return id == known ? adm : nil }
        )
    }

    func testAPlayersInvitationOpensHerClinicPage() async throws {
        let reads = Reads()
        let shown = try await resolver(mine: clinicId, roster: nil, reads: reads)
            .destination(for: .registration(registrationId), isAdmin: false)
        XCTAssertEqual(shown, .playerClinic(clinicPublic()))
        XCTAssertEqual(reads.roster, 0, "A player must never ask registrations_admin")
        XCTAssertEqual(reads.adminClinic, 0, "A player must never ask clinics_admin")
    }

    func testTaraOpensSomeoneElsesRegistrationOnHerPage() async throws {
        let reads = Reads()
        let shown = try await resolver(mine: nil, roster: clinicId, reads: reads)
            .destination(for: .registration(registrationId), isAdmin: true)
        XCTAssertEqual(shown, .adminClinic(clinicAdmin()))
        XCTAssertEqual(reads.mine, 1, "Her own registrations are asked first")
    }

    func testAnAdminsOwnRegistrationOpensThePlayerPage() async throws {
        let reads = Reads()
        let shown = try await resolver(mine: clinicId, roster: clinicId, reads: reads)
            .destination(for: .registration(registrationId), isAdmin: true)
        XCTAssertEqual(shown, .playerClinic(clinicPublic()))
        XCTAssertEqual(reads.roster, 0)
    }

    func testAPlayerWithSomeoneElsesRegistrationGetsNothing() async throws {
        let reads = Reads()
        let shown = try await resolver(mine: nil, roster: clinicId, reads: reads)
            .destination(for: .registration(registrationId), isAdmin: false)
        XCTAssertNil(shown)
        XCTAssertEqual(reads.roster, 0)
    }

    func testAClinicOpensThePageForWhoeverAsks() async throws {
        let reads = Reads()
        let player = try await resolver(mine: nil, roster: nil, reads: reads)
            .destination(for: .clinic(clinicId), isAdmin: false)
        XCTAssertEqual(player, .playerClinic(clinicPublic()))
        let tara = try await resolver(mine: nil, roster: nil, reads: reads)
            .destination(for: .clinic(clinicId), isAdmin: true)
        XCTAssertEqual(tara, .adminClinic(clinicAdmin()))
        XCTAssertEqual(reads.mine + reads.roster, 0, "A clinic needs no registration lookup")
    }

    func testAnEndedClinicStaysANote() async throws {
        let reads = Reads()
        let viaRegistration = try await resolver(mine: clinicId, roster: nil, ended: true, reads: reads)
            .destination(for: .registration(registrationId), isAdmin: false)
        let viaClinic = try await resolver(mine: nil, roster: nil, ended: true, reads: reads)
            .destination(for: .clinic(clinicId), isAdmin: false)
        XCTAssertNil(viaRegistration)
        XCTAssertNil(viaClinic)
    }

    /// The bell's navigation and the push sheet key on this identity: the same
    /// clinic as a player page and as Tara's page are different screens.
    func testDestinationsCompareByClinicAndSide() {
        XCTAssertEqual(NotificationDestination.playerClinic(clinicPublic()), .playerClinic(clinicPublic()))
        XCTAssertNotEqual(NotificationDestination.playerClinic(clinicPublic()), .adminClinic(clinicAdmin()))
        XCTAssertEqual(NotificationDestination.adminClinic(clinicAdmin()).id, clinicId)
    }

    // MARK: - the spot (Tara, 2026-11-23: "have it go directly to the actual notification spot")

    func testEachAdminTypeLandsOnItsSection() {
        XCTAssertEqual(AdminClinicFocus(notificationType: "LATE_REQUEST"), .lateRequests)
        XCTAssertEqual(AdminClinicFocus(notificationType: "invitation_accepted"), .youreIn)
        XCTAssertEqual(AdminClinicFocus(notificationType: "invitation_declined"), .waitlist)
        XCTAssertEqual(AdminClinicFocus(notificationType: "player_canceled"), .canceled)
        XCTAssertNil(AdminClinicFocus(notificationType: "clinic_message"))
        XCTAssertNil(AdminClinicFocus(notificationType: nil))
    }

    func testTarasLateRequestOpensHerPageAtTheRequests() async throws {
        let shown = try await resolver(mine: nil, roster: nil, reads: Reads())
            .destination(for: .clinic(clinicId), isAdmin: true, type: "LATE_REQUEST")
        guard case .adminClinic(let clinic, let focus)? = shown else { return XCTFail("Not her clinic page: \(String(describing: shown))") }
        XCTAssertEqual(clinic.id, clinicId)
        XCTAssertEqual(focus, .lateRequests)
    }

    func testTarasCancellationViaRegistrationLandsOnCanceled() async throws {
        let shown = try await resolver(mine: nil, roster: clinicId, reads: Reads())
            .destination(for: .registration(registrationId), isAdmin: true, type: "player_canceled")
        guard case .adminClinic(_, let focus)? = shown else { return XCTFail("Not her clinic page") }
        XCTAssertEqual(focus, .canceled)
    }

    private func player() -> PlayerSearchResult {
        PlayerSearchResult(id: registrationId, firstName: "Gina", lastName: "Moreau", kind: "adult", age: nil,
                           adultRating: 2.5, isMember: true, isActive: true, hasNotes: false,
                           levelNote: nil, waiverAccepted: true)
    }

    /// A level request names a player: Tara lands on that player's page,
    /// where Approve and Decline are. A player never asks for anyone.
    func testALevelRequestOpensThePlayersPageForTaraOnly() async throws {
        let p = player()
        var asked = 0
        let base = resolver(mine: nil, roster: nil, reads: Reads())
        var withPlayer = base
        withPlayer.adminPlayer = { id in asked += 1; return id == p.id ? p : nil }
        let tara = try await withPlayer.destination(for: .player(p.id), isAdmin: true, type: "level_request")
        XCTAssertEqual(tara, .adminPlayer(p))
        let member = try await withPlayer.destination(for: .player(p.id), isAdmin: false, type: "clinic_message")
        XCTAssertNil(member, "A player's message from Tara is a note")
        XCTAssertEqual(asked, 1, "A player must never ask for a player page")
        XCTAssertEqual(NotificationTarget(entityType: "player", entityId: p.id), .player(p.id))
    }

    /// Issue #203: a parent's program or drop-in request is answered in
    /// Action Needed, so its alert opens that. It never looks the child up:
    /// a child who also has a level request would open the wrong page.
    func testAParentsRequestOpensActionNeededForTaraOnly() async throws {
        let p = player()
        var asked = 0
        var withPlayer = resolver(mine: nil, roster: nil, reads: Reads())
        withPlayer.adminPlayer = { _ in asked += 1; return p }
        for type in ["program_request", "dropin_request", "signup_request"] {
            let tara = try await withPlayer.destination(for: .player(p.id), isAdmin: true, type: type)
            XCTAssertEqual(tara, .actionNeeded, type)
            let parent = try await withPlayer.destination(for: .player(p.id), isAdmin: false, type: type)
            XCTAssertNil(parent, "\(type): only Tara has Action Needed")
        }
        XCTAssertEqual(asked, 0, "A request looked up the child's player page")
    }

    func testATappedPushCarriesItsType() {
        let tap = PushTap(userInfo: ["type": "LATE_REQUEST", "entity_type": "clinic",
                                     "entity_id": clinicId.uuidString.lowercased()])
        XCTAssertEqual(tap.type, "LATE_REQUEST")
    }

    // MARK: - a push while the app is open, and a tapped push (review, 2026-09-27)

    /// The rule: a banner shows only while someone is signed in. On a shared
    /// phone, a push that lands after sign-out must not show the previous
    /// account's words.
    func testNoBannerWhileSignedOut() {
        XCTAssertEqual(NotificationRouter.presentationOptions(signedIn: false), [])
        XCTAssertEqual(NotificationRouter.presentationOptions(signedIn: true), [.banner, .list, .sound])
    }

    /// The flag that rule reads is written by SessionStore.phase's didSet.
    /// A banner with the app open never appeared on the simulator
    /// (backlog, 2026-10-03), so this pins the wiring, not only the rule:
    /// every phase change reaches the router, both ways.
    @MainActor func testSigningInAndOutReachesTheRouter() {
        let session = SessionStore()
        session.phase = .signedIn
        XCTAssertTrue(NotificationRouter.shared.signedIn, "Signed in, yet the router would hide every banner")
        session.phase = .signedOut
        XCTAssertFalse(NotificationRouter.shared.signedIn, "Signed out, yet the router would show the last account's banners")
        session.phase = .needsProfile
        XCTAssertFalse(NotificationRouter.shared.signedIn)
        session.phase = .signedIn
        XCTAssertTrue(NotificationRouter.shared.signedIn)
    }

    /// The rule: a tapped push stays pending until its screen is on screen.
    /// Only then is it marked read.
    func testATapIsShownOnlyWhenNothingElseIsPresented() {
        XCTAssertEqual(NotificationRouter.step(tapStillPending: true, bellIsOpen: false,
                                               somethingPresented: false, found: .screen), .present)
        XCTAssertEqual(NotificationRouter.step(tapStillPending: true, bellIsOpen: false,
                                               somethingPresented: true, found: .screen), .wait,
                       "another sheet is up: iOS would refuse the presentation and the tap would be lost")
    }

    func testTheBellOpeningDuringTheLookupTakesTheTap() {
        XCTAssertEqual(NotificationRouter.step(tapStillPending: true, bellIsOpen: true,
                                               somethingPresented: true, found: .screen), .leaveForBell)
    }

    func testATapTakenElsewhereIsNotShownTwice() {
        // The bell took it, or sign-out cleared it.
        XCTAssertEqual(NotificationRouter.step(tapStillPending: false, bellIsOpen: false,
                                               somethingPresented: false, found: .screen), .drop)
    }

    /// Nothing to open: the bell's list, where the words are, once nothing
    /// else is up. No signal: said, and the tap is kept to try again.
    func testATapWithNowhereToGoOpensTheListAndNoSignalSaysSo() {
        func step(_ found: NotificationRouter.Lookup, presented: Bool = false) -> NotificationRouter.TapStep {
            NotificationRouter.step(tapStillPending: true, bellIsOpen: false, somethingPresented: presented, found: found)
        }
        XCTAssertEqual(step(.nothing), .openList)
        XCTAssertEqual(step(.unreachable), .sayUnreachable)
        XCTAssertEqual(step(.nothing, presented: true), .wait)
        XCTAssertEqual(step(.unreachable, presented: true), .wait)
    }

    // MARK: - a parent's child

    private let quinn = Child(id: UUID(), firstName: "Quinn", lastName: "Reyes", dateOfBirth: "2016-05-04", age: 10, waiverStatus: .signed)

    /// Tara's answers and messages about a child name the child; an Elite
    /// day's invitation names a registration my_registrations does not list.
    func testANotificationAboutMyChildOpensTheChildsPage() async throws {
        let child = quinn, registration = registrationId
        var mine = resolver(mine: nil, roster: nil, reads: Reads())
        mine.myChild = { $0 == child.id ? child : nil }
        mine.childRegistered = { $0 == registration ? child : nil }
        for type in ["session_signed_up", "dropin_approved", "dropin_declined", "clinic_message"] {
            let shown = try await mine.destination(for: .player(child.id), isAdmin: false, type: type)
            XCTAssertEqual(shown, .child(child), type)
        }
        let invited = try await mine.destination(for: .registration(registration), isAdmin: false, type: "invitation_received")
        XCTAssertEqual(invited, .child(child))
        let someoneElse = try await mine.destination(for: .player(UUID()), isAdmin: false, type: "clinic_message")
        XCTAssertNil(someoneElse)
    }

    /// No signal is not "nothing to open"; a refusal is.
    func testNoSignalThrowsAndARefusalIsNothing() async throws {
        var offline = resolver(mine: nil, roster: nil, reads: Reads())
        offline.publicClinic = { _ in throw URLError(.notConnectedToInternet) }
        do {
            _ = try await offline.destination(for: .clinic(clinicId), isAdmin: false)
            XCTFail("read no signal as nothing to open")
        } catch {}
        var refused = resolver(mine: nil, roster: nil, reads: Reads())
        refused.publicClinic = { _ in throw PostgrestError(code: "42501", message: "permission denied") }
        let shown = try await refused.destination(for: .clinic(clinicId), isAdmin: false)
        XCTAssertNil(shown)
    }
}

@MainActor
final class NotificationSheetTests: XCTestCase {
    func testTheListIsNotCalledEmptyBeforeAnAnswer() {
        XCTAssertEqual(NotificationsView.stage(answered: false, isEmpty: true, failed: false), .waiting)
        XCTAssertEqual(NotificationsView.stage(answered: true, isEmpty: true, failed: false), .empty)
        XCTAssertEqual(NotificationsView.stage(answered: true, isEmpty: true, failed: true), .failed)
        XCTAssertEqual(NotificationsView.stage(answered: true, isEmpty: false, failed: true), .list)
    }

    /// The sheet around a page hears that its note is unsaved, so its Done
    /// steps aside for the page's own Back.
    func testAnUnsavedNoteReachesTheSheetAroundIt() async throws {
        for unsaved in [true, false] {
            let heard = Heard()
            let page = Text("Player")
                .keepsUnsaved(unsaved, asking: .constant(false), question: "") {}
                .onPreferenceChange(UnsavedKey.self) { value in MainActor.assumeIsolated { heard.value = value } }
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: page)
            window.isHidden = false
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(heard.value, unsaved)
            window.isHidden = true
        }
    }

    @MainActor private final class Heard { var value: Bool? }
}
