//
//  SignOutTests.swift
//  FXETennisTests
//
//  A shared phone. The rules, not the code:
//
//    * Once Sign Out is tapped, whoever holds the phone next never opens it as
//      the person who left: not after the app was closed half way, not from a
//      token refresh that answered late.
//    * Ending one login never touches a later one, the same person's included.
//    * Nothing the leaving person saw is left on the phone, and a late answer
//      does not put it back.
//    * If the server could not be told, the phone stops taking alerts itself.
//    * A sign-in waits until the sign-out before it is done.
//

import XCTest
import Supabase
@testable import FXETennis

@MainActor
final class SignOutTests: XCTestCase {
    /// Where the app's own client keeps its login (supabase-swift's name).
    private let key = "sb-\(supabaseProjectURL.host!.split(separator: ".")[0])-auth-token"
    private let maria = UUID()

    override func tearDown() async throws {
        try? LoginStorage().remove(key: key)
        SnapshotStore.shared.removeAll()
    }

    /// One sign-in; `renewed` is the same one after a token refresh.
    private func login(_ user: UUID, session: UUID = UUID(), renewed: Bool = false) -> Session {
        func part(_ json: String) -> String {
            Data(json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let token = [#"{"alg":"none"}"#, #"{"sub":"\#(user)","session_id":"\#(session)","renewed":\#(renewed)}"#, "x"]
            .map(part).joined(separator: ".")
        return Session(accessToken: token, tokenType: "bearer", expiresIn: 3600,
                       expiresAt: Date().timeIntervalSince1970 + 3600, refreshToken: "r",
                       user: User(id: user, appMetadata: [:], userMetadata: [:], aud: "authenticated",
                                  createdAt: Date(), updatedAt: Date()))
    }

    private func signedIn(_ login: Session, as name: String) throws -> Account {
        try LoginStorage().store(key: key, value: JSONEncoder().encode(login))
        XCTAssertEqual(supabase.auth.currentUser?.id, login.user.id, "the app's client reads this login")
        let account = Account(id: login.user.id, firstName: name, lastName: "Lopez", email: nil, phone: nil,
                              accountType: "adult", role: "member", cardBrand: nil, cardLast4: nil)
        SnapshotStore.shared.update(for: login.user.id) { $0.account = account }
        return account
    }

    // MARK: closed in the middle

    func testALaunchFinishesASignOutThatWasCutShort() async throws {
        let left = login(maria)
        _ = try signedIn(left, as: "Maria")
        EndedLogin.mark(left)                       // and then the app was closed

        let session = SessionStore()
        var told = false
        var known: Account?
        session.unregisterPhone = { await MainActor.run { told = true; known = session.account }; return true }
        await session.bootstrap()
        XCTAssertEqual(session.phase, .signedOut)
        XCTAssertNil(session.account)
        XCTAssertNil(known)
        XCTAssertTrue(told, "the server still has to forget this phone")
        XCTAssertNil(supabase.auth.currentSession, "nobody's login is left on the phone")
        XCTAssertNil(SnapshotStore.shared.load(for: maria))
    }

    func testALaunchKeepsWhoeverSignedInAfterwards() async throws {
        EndedLogin.mark(login(maria))
        for person in [UUID(), maria] {             // someone else, then Maria herself again
            let account = try signedIn(login(person), as: "Ann")
            let session = SessionStore()
            session.unregisterPhone = { XCTFail("nobody asked to sign out"); return true }
            await session.bootstrap()
            XCTAssertEqual(session.phase, .signedIn)
            XCTAssertEqual(session.account?.id, account.id)
            XCTAssertEqual(supabase.auth.currentUser?.id, person)
        }
    }

    /// The mark is there before the first wait, so there is no moment at which
    /// closing the app loses it.
    func testSignOutIsMarkedBeforeAnythingIsAsked() async throws {
        let left = login(maria)
        _ = try signedIn(left, as: "Maria")
        let session = SessionStore()
        var marked = false
        session.unregisterPhone = {
            await MainActor.run { marked = EndedLogin.matches(supabase.auth.currentSession) }
            return true
        }
        await session.signOut()
        XCTAssertTrue(marked)
        XCTAssertNil(supabase.auth.currentSession)
    }

    /// Accept on a lock-screen invitation, with the sign-out unfinished.
    func testAnInvitationIsNotAnsweredForSomeoneWhoLeft() async throws {
        let left = login(maria)
        _ = try signedIn(left, as: "Maria")
        EndedLogin.mark(left)
        guard case .noSession = await InvitationActions.send(accept: true, registrationId: UUID()) else {
            return XCTFail("nobody is signed in")
        }
    }

    // MARK: a token refresh that answers late

    private final class Memory: AuthLocalStorage, @unchecked Sendable {
        var kept: [String: Data] = [:]
        func store(key: String, value: Data) throws { kept[key] = value }
        func retrieve(key: String) throws -> Data? { kept[key] }
        func remove(key: String) throws { kept[key] = nil }
    }

    func testALateRefreshCannotPutTheLoginBack() throws {
        let storage = LoginStorage(base: Memory())
        func put(_ login: Session) throws { try storage.store(key: key, value: JSONEncoder().encode(login)) }
        func kept() throws -> Session? {
            try storage.retrieve(key: key).map { try JSONDecoder().decode(Session.self, from: $0) }
        }
        let id = UUID()
        let left = login(maria, session: id), renewed = login(maria, session: id, renewed: true)
        try put(left)
        EndedLogin.mark(left)
        try put(renewed)
        XCTAssertEqual(try kept()?.accessToken, renewed.accessToken, "still needed to tell the server")

        try storage.remove(key: key)
        try put(renewed)
        XCTAssertNil(try kept(), "answered after the sign-out")

        let next = login(UUID())
        try put(next)
        try put(renewed)
        XCTAssertEqual(try kept()?.user.id, next.user.id, "nor over the next person's")

        let again = login(maria)
        try put(again)
        XCTAssertEqual(try kept()?.accessToken, again.accessToken, "Maria herself can sign in again")

        try storage.store(key: "verifier", value: Data("x".utf8))
        XCTAssertEqual(try storage.retrieve(key: "verifier"), Data("x".utf8), "anything else passes through")
    }

    // MARK: what is left on the phone

    func testSignOutClearsWhatTheAppShowed() async throws {
        _ = try signedIn(login(maria), as: "Maria")
        let session = SessionStore()
        session.unregisterPhone = { true }
        await session.signOut()
        XCTAssertNil(SnapshotStore.shared.load(for: maria))
    }

    /// Answers that land while the login is still being ended.
    func testALateAnswerDoesNotSaveTheLeavingPersonAgain() async throws {
        let account = try signedIn(login(maria), as: "Maria")
        let session = SessionStore()
        session.account = account
        let asked = session.generation
        let clinics = ClinicsViewModel(reads: .init(clinics: { [] }, registrations: { [] }, beyond: { [] }))
        var taken = true
        session.unregisterPhone = {
            await clinics.load()
            await MainActor.run { taken = session.refreshed(account, from: asked) }
            return true
        }
        await session.signOut()
        XCTAssertFalse(taken, "the card check")
        XCTAssertNil(session.account)
        XCTAssertNil(SnapshotStore.shared.load(for: maria), "the clinics list")
    }

    func testTheCardCheckCountsWhileSignedIn() {
        let session = SessionStore()
        let account = Account(id: maria, firstName: "Maria", lastName: "Lopez", email: nil, phone: nil,
                              accountType: "adult", role: "member", cardBrand: "visa", cardLast4: "4242")
        XCTAssertTrue(session.refreshed(account, from: session.generation))
        XCTAssertEqual(session.account?.cardLast4, "4242")
    }

    // MARK: alerts, and the next sign-in

    func testAlertsStopHereOnlyWhenTheServerCouldNotBeTold() async {
        for told in [true, false] {
            let session = SessionStore()
            var stopped = false
            session.unregisterPhone = { told }
            session.stopReceiving = { stopped = true }
            await session.signOut()
            XCTAssertEqual(stopped, !told)
        }
    }

    func testASignInWaitsForTheSignOutBeforeIt() async {
        let session = SessionStore()
        let (gate, open) = AsyncStream<Void>.makeStream()
        var order: [String] = []
        session.unregisterPhone = {
            for await _ in gate { break }
            await MainActor.run { order.append("out") }
            return true
        }
        session.requestSignIn = { _, _ in
            await MainActor.run { order.append("in") }
            throw URLError(.timedOut)
        }
        let leaving = Task { await session.signOut() }
        while session.phase != .signedOut { await Task.yield() }
        let next = Task { await session.signIn(email: "ann@fxe.test", password: "x") }
        for _ in 0..<200 { await Task.yield() }
        open.yield(); open.finish()
        await leaving.value
        await next.value
        XCTAssertEqual(order, ["out", "in"])
    }
}
