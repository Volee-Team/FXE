//
//  Session.swift
//  FXETennis
//
//  Auth state and the signed-in identity, in one observable store injected at
//  the root. Screens read `session.activePlayer` / `session.account` rather than
//  reaching for the client. `activePlayer` is "me": the account's adult
//  player, never one of its children (`me(in:)`, audit S1, 2026-12-21).
//
//  "NO ROW" IS NOT "NO ANSWER" (MVP audit item 9, 2026-09-27). A profile load
//  that worked and found no `accounts` row means sign-up is unfinished, and
//  the profile screen finishes it. A load that FAILED means nothing about the
//  person: with one bar of signal at the courts, the old catch-all set the
//  account to nil, which sent a returning member to "Almost there!" at launch
//  and, mid-session, blanked `activePlayer`, flipping prices to non-member and
//  making Register return silently. So a failure now keeps the last known
//  identity, and at launch, with none known yet, shows "Couldn't reach the
//  server" with Try again (`.loadFailed`) instead of guessing.
//
//  A LOAD BELONGS TO WHOEVER STARTED IT (review, 2026-09-27). A profile load
//  in flight when Sign out is tapped used to land afterwards and route back
//  to `.signedIn` with the previous person's data in memory. `generation`
//  counts sign-outs; every load captures it when it starts, and an answer
//  from an older generation is dropped (`.superseded`). And once
//  supabase-swift has dropped the stored session (the server ended it, the
//  account was deleted), a load that fails or finds no row signs out, rather
//  than Try again forever or signed in with nobody (`next(after:...)`).
//
//  INSTANT OPEN (2026-09-28). The last good answer is kept on the phone for
//  the person whose session is stored there (`Snapshot`), and a launch shows
//  it at once while the real load runs. It is the same "keep the last known
//  identity" rule, extended across launches: a server that ends the session
//  still signs out (and removes every snapshot), and with no signal the app
//  stays on what it knew instead of "Couldn't reach the server".
//

import Foundation
import Supabase
import Observation

@MainActor
@Observable
final class SessionStore {

    enum Phase: Equatable {
        case loading        // deciding whether we're signed in
        case signedOut
        case needsProfile   // authenticated, and the server says no accounts row yet
        case loadFailed     // authenticated, but who you are could not be loaded
        case signedIn
    }

    /// What one profile load found.
    enum ProfileLoad: Equatable {
        case loaded                   // the accounts row came back
        case noProfile                // the request worked; there is no row
        case failed(RequestFailure)   // the request did not work; nothing was changed
        case superseded               // signed out while it ran; its answer was dropped
    }

    /// Where the app goes after a profile load.
    enum Next: Equatable {
        case stay                       // a dropped answer changes nothing
        case show(Phase)
        case loadFailed(RequestFailure)
        case signOut
    }

    /// Bumped by signOut, at its start and its end. A load captures it when
    /// it starts; an answer from an older generation is dropped.
    @ObservationIgnored private(set) var generation = 0

    /// The rule, separate from the network so it is unit-tested
    /// (SessionResilienceTests). `hasAuthSession` is whether supabase-swift
    /// still holds a stored session once the load has returned: it keeps an
    /// expired one it could not refresh for lack of signal, and drops one
    /// the server refused, so its absence means nobody can be loaded again.
    nonisolated static func next(after load: ProfileLoad, knowsSomeone: Bool, hasAuthSession: Bool) -> Next {
        switch load {
        case .superseded:
            return .stay
        case .loaded:
            return .show(.signedIn)
        case .noProfile:
            // Unfinished sign-up, never "signed in with no account".
            return hasAuthSession ? .show(.needsProfile) : .signOut
        case .failed(let failure):
            if !hasAuthSession { return .signOut }
            return knowsSomeone ? .show(.signedIn) : .loadFailed(failure)
        }
    }

    /// The gates the server can refuse a registration for (decision 0013 §4,
    /// 0015 §5, and 0024 for a declined card). The app reopens the matching
    /// step when it does.
    enum Gate: Equatable { case waiver, card, cardDeclined }

    var phase: Phase = .loading {
        // A banner for a push that lands while nobody is signed in would show
        // the previous account's words on a shared phone (PushAppDelegate).
        didSet { NotificationRouter.shared.signedIn = phase == .signedIn }
    }
    var account: Account? {
        // A new card cleared the decline (or someone else signed in): the
        // step asked for after a refusal has done its job, and a decline next
        // month must not reopen it unasked.
        // Written only when it changes: an @Observable write invalidates
        // every view that reads it (the root's card sheet) even when the
        // value is the same, and profiles load often.
        didSet {
            if cardChangeRequested, account?.isCardDeclined != true { cardChangeRequested = false }
            if cardAskRequested, account?.hasCard == true { cardAskRequested = false }
        }
    }
    /// nil until known; false shows the waiver over the app (decision 0013),
    /// unless the player does not play (`waiverWallDue`).
    var waiverAccepted: Bool? {
        didSet { if waiverAccepted == true { waiverAskRequested = false } }
    }
    /// Register, a late request or Accept was refused for no waiver
    /// (register_for_clinic; the other two since 20261210000002): the waiver
    /// opens over the page that asked (`stepSheet`), even for someone who
    /// said they do not play. Forgotten at sign-out.
    var waiverAskRequested = false
    /// Not now on the waiver (John, 2026-12-10): the app opens without it
    /// until the next launch or sign-out. A refusal that needs it (Register,
    /// a late request, Accept) still asks, and the server still refuses an
    /// unsigned adult whatever this says.
    var waiverDeferred = false
    /// The waiver comes before the app, except for a parent who does not play.
    /// Tara, 2026-12-09 (question 191): "They do not need to sign adult
    /// waiver unless they play". Not playing is "I am not planning on playing
    /// myself", which saves no rating (decision 0067). When such a parent
    /// registers for a clinic themselves, the server refuses an unsigned
    /// adult (`waiver_required`) and `reopen(.waiver)` asks then, in a sheet:
    /// the wall would throw away the page and the note they typed on it.
    var waiverWallDue: Bool {
        Self.waiverWallDue(accepted: waiverAccepted, exempt: skipsPlayerSteps,
                           plays: activePlayer.map { $0.adultRating != nil } ?? true,
                           asked: waiverAskRequested, deferred: waiverDeferred)
    }
    static func waiverWallDue(accepted: Bool?, exempt: Bool, plays: Bool, asked: Bool, deferred: Bool = false) -> Bool {
        accepted == false && !exempt && plays && !deferred && !asked
    }
    /// A refusal asked for the waiver.
    private var waiverAskShown: Bool { waiverAccepted == false && waiverAskRequested && !skipsPlayerSteps }

    /// A step a refusal asked for, shown over the page it came from.
    enum StepSheet: Identifiable { case waiver, card; var id: Self { self } }
    /// The waiver first, then the card. The card does not wait for this
    /// person's own waiver: a parent who does not play has none to sign, and
    /// a child's sign-up needs only the card.
    var stepSheet: StepSheet? { waiverAskShown ? .waiver : cardStepShown ? .card : nil }
    /// The screens that can show `stepSheet`, the one on top last. iOS refuses
    /// a sheet from a screen that is already under one, so the bell and a
    /// tapped push show it themselves.
    var stepHosts: [UUID] = []
    /// The step this screen should show: only the one on top shows it.
    func stepSheet(on host: UUID) -> StepSheet? { stepHosts.last == host ? stepSheet : nil }
    /// How many of the steps are done. Going up means what a refusal said is
    /// no longer true, and the page that said it clears its line.
    var stepsPassed: Int {
        [waiverAccepted == true, account?.hasCard == true, account?.isCardDeclined != true].filter { $0 }.count
    }
    /// Closed with the card still not saved: the next refusal asks again.
    func closeCardStep() {
        cardChangeRequested = false
        cardAskRequested = false
        cardStepPolicy = .clinics
    }
    /// Not now: back to the app; a refusal will ask again.
    func deferWaiver() {
        waiverDeferred = true
        waiverAskRequested = false
    }
    /// Consent on file for the current card-permission words (decision 0015).
    var cardConsent: Bool?
    /// Payments are on and a card is required (app_settings). Since decision
    /// 0041 (Tara, 2026-10-15: "It stopped me from even looking") this no
    /// longer stops anyone at onboarding: the card is asked for when Register
    /// or Accept needs it (`cardAskRequested`).
    var cardsRequired = false
    /// Tara and her pros never see the waiver or the card step: she is
    /// exempt on the server, and her pros "No" (question 96, 2026-10-12).
    var skipsPlayerSteps: Bool { account?.isAdmin == true || account?.isPro == true }
    /// A card is due: cards required, none saved, a player. Shown only once
    /// asked for (`cardAskRequested`), never as a wall after the waiver.
    var cardStepDue: Bool {
        cardsRequired && account != nil && account?.hasCard != true && !skipsPlayerSteps
    }
    /// Register or Accept was refused for no card (`card_required`): the card
    /// step opens, closable, and the player keeps browsing if they close it
    /// (decision 0041 item 1, and Apple's reviewer, who has no card to add).
    var cardAskRequested = false
    /// Register or Accept was refused for a declined card (decision 0024):
    /// the card step opens so a new card can be saved. It closes itself once
    /// the webhook has recorded one (the decline is cleared, `account` above).
    var cardChangeRequested = false
    /// Which policy sentence the card step shows: the juniors one when a
    /// junior session sign-up or drop-in request opened it (Tara,
    /// 2026-12-02), else the clinic one. Set by `reopen`.
    var cardStepPolicy: CardPolicy = .clinics
    /// The card step is up: a refusal asked for a first card, or a new one.
    /// A declined card alone takes nothing over: browsing, My Clinics and
    /// cancelling all still work; only Register and Accept are refused.
    var cardStepShown: Bool {
        (cardStepDue && cardAskRequested)
            || (cardChangeRequested && account?.isCardDeclined == true && !skipsPlayerSteps)
    }
    var players: [PlayerProfile] = []
    var activePlayer: PlayerProfile?
    /// The one-time gender question is due (decision 0044): a player who has
    /// not answered yet, asked once, before Home. Tara and her pros are not
    /// asked, as with the waiver. The server lists everything to someone who
    /// has not answered, so a failed load leaves nothing hidden by mistake.
    var genderNeeded: Bool {
        guard let player = activePlayer else { return false }
        return player.gender == nil && !skipsPlayerSteps
    }
    /// This app is below app_settings.min_app_version: UpdateRequiredView
    /// replaces the app (20261130000005). Read with every profile load, so
    /// after sign-in and on each return to the front; a read that fails, or
    /// a value that is not a version, leaves it false (fail open).
    var updateRequired = false
    var authError: String?
    /// Why the identity could not be loaded; shown by LoadFailedView.
    var loadFailureLine: String?

    /// Coming back to the app reloads the profile and the gates, at most once
    /// per 30 seconds (MVP audit item 8). Any load resets the clock.
    @ObservationIgnored private var foregroundThrottle = ReloadThrottle()

    /// Called once at launch. Restores a session if one exists, then loads the
    /// profile so screens have an identity before they render.
    func bootstrap() async {
        #if DEBUG
        // UI tests own their session: start every run signed out so the suite
        // controls who is logged in. Without this, a session left behind by a
        // previous run (or a manual poke at the simulator) makes the app skip
        // the auth screen and every test fails with "Sign-in screen never
        // appeared" — which is exactly how this was found.
        if ProcessInfo.processInfo.environment["UITEST_SIGNED_OUT"] == "1" {
            // A snapshot from an earlier run would show that run's database.
            SnapshotStore.shared.removeAll()
            try? await supabase.auth.signOut(scope: .local)
            account = nil; players = []; activePlayer = nil
            phase = .signedOut
            return
        }
        #endif
        await restore()
    }

    /// LoadFailedView's Try again: the same path as launch, minus the UI-test
    /// sign-out above.
    func retry() async { await restore() }

    /// Restores the stored session and loads who it belongs to.
    private func restore() async {
        // The app was closed in the middle of a sign-out: finish it.
        if EndedLogin.matches(supabase.auth.currentSession) {
            await signOut()
            return
        }
        let started = generation
        showSnapshotIfAny()
        do {
            _ = try await supabase.auth.session
        } catch {
            guard started == generation else { return }   // signed out meanwhile
            // No stored session, or one the server has ended: sign in. But an
            // expired session that could not be REFRESHED for lack of signal is
            // still on this phone, and the sign-in screen would be the wrong
            // answer; say what happened and let them retry, or, when the
            // snapshot already shows who this is, stay on it.
            let failure = RequestFailure(error)
            if failure.isNoAnswer {
                if account == nil { fail(failure) }
            } else {
                // Ended by the server (signed out everywhere, or deleted):
                // signOut() never runs on this path, and with no session the
                // server cannot be asked to forget this phone, so the phone
                // stops taking pushes itself until someone signs in.
                stopReceiving()
                await clearThisPhone()
                guard started == generation else { return }
                forgetIdentity()
                phase = .signedOut
            }
            return
        }
        guard started == generation else { return }
        await settle(await loadProfile())
    }

    /// Routes after a load, reading whether supabase-swift still holds a
    /// session once the load has returned, and signs out when it does not.
    private func settle(_ load: ProfileLoad) async {
        if route(after: load, hasAuthSession: supabase.auth.currentUser != nil) {
            await signOut()
        }
    }

    /// Where a launch, a sign-in or a retry goes once the profile load is in.
    /// An authenticated user with no profile row used to be sent back to
    /// signedOut with no explanation, which was a dead end: their auth user
    /// already existed, so signing up again failed too. `.noProfile` routes to
    /// the screen that finishes the job. A failed load never does. Returns
    /// true when the caller must sign out (`settle` does).
    @discardableResult
    func route(after load: ProfileLoad, hasAuthSession: Bool = true) -> Bool {
        switch Self.next(after: load, knowsSomeone: account != nil, hasAuthSession: hasAuthSession) {
        case .stay:
            return false
        case .show(let next):
            if next != .loadFailed { loadFailureLine = nil }
            phase = next                   // .signedIn after a failure keeps who we knew
            return false
        case .loadFailed(let failure):
            fail(failure)
            return false
        case .signOut:
            return true
        }
    }

    private func fail(_ failure: RequestFailure) {
        loadFailureLine = failure.line ?? "Something went wrong. Please try again."
        phase = .loadFailed
    }

    /// Which of the account's players is "me": the adult row, else the first
    /// (the members' site's rule, web/play/play.js). Audit S1, 2026-12-21:
    /// since juniors (decision 0057) a parent's children are `players` rows
    /// under the same account, and Postgres returns rows in no fixed order,
    /// so `players.first` could be the child after the parent's row was
    /// updated. The app would then greet, price, register and save Edit
    /// Profile as the child. RLS already returns only the adult to a member;
    /// an admin with children, and a snapshot saved before that policy, still
    /// hold the junior rows, so the choice is made here, at read time.
    nonisolated static func me(in players: [PlayerProfile]) -> PlayerProfile? {
        players.first { $0.kind == "adult" } ?? players.first
    }

    /// Instant open: at launch, with nobody known yet, the snapshot of the
    /// person whose session is stored on this phone. Only a snapshot with an
    /// account counts: an unfinished sign-up still goes through the load.
    private func showSnapshotIfAny() {
        guard account == nil,
              let user = supabase.auth.currentUser,
              let snapshot = SnapshotStore.shared.load(for: user.id)
        else { return }
        show(snapshot)
    }

    /// Internal, not private, so a test can open a snapshot without a network.
    func show(_ snapshot: Snapshot) {
        guard let known = snapshot.account else { return }
        account = known
        players = snapshot.players
        activePlayer = Self.me(in: snapshot.players)
        waiverAccepted = snapshot.waiverAccepted
        cardConsent = snapshot.cardConsent
        cardsRequired = snapshot.cardsRequired
        phase = .signedIn
    }

    /// The waiver was just signed: kept for the next launch too, which with
    /// no signal would otherwise show the waiver again.
    func waiverSigned(user: UUID? = SnapshotStore.currentUserId, in store: SnapshotStore = .shared) {
        waiverAccepted = true
        saveSnapshot(user: user, in: store)
    }

    /// The account re-read alone, while a saved card is waited for. False,
    /// and nothing changed, when a sign-out happened while it was asked.
    func refreshed(_ fresh: Account, from started: Int) -> Bool {
        guard started == generation else { return false }
        account = fresh
        saveSnapshot()
        return true
    }

    /// Keeps who this is and the three gates for the next launch.
    func saveSnapshot(user: UUID? = SnapshotStore.currentUserId, in store: SnapshotStore = .shared) {
        guard let user, account != nil else { return }
        let (known, all, waiver, consent, required) = (account, players, waiverAccepted, cardConsent, cardsRequired)
        store.update(for: user) {
            $0.account = known
            $0.players = all
            $0.waiverAccepted = waiver
            $0.cardConsent = consent
            $0.cardsRequired = required
        }
    }

    /// Internal, not private, so a test can sign out without a network.
    func forgetIdentity() {
        account = nil
        players = []
        activePlayer = nil
        waiverAccepted = nil
        waiverAskRequested = false
        waiverDeferred = false
        cardConsent = nil
        cardsRequired = false
        cardChangeRequested = false
        cardAskRequested = false
        cardStepPolicy = .clinics
    }

    /// Loads the account, its players and the two gates. A failure changes
    /// nothing that was known before it (see the header).
    @discardableResult
    func loadProfile() async -> ProfileLoad {
        let started = generation
        let fetched: Result<(account: Account?, players: [PlayerProfile]), Error>
        do {
            let account = try await ProfileRepository.myAccount()
            let players = try await ProfileRepository.myPlayers()
            fetched = .success((account, players))
        } catch {
            fetched = .failure(error)
        }
        let result = apply(fetched, from: started)
        // No account on the server: nothing on this phone should open as one.
        if result == .noProfile { SnapshotStore.shared.removeAll() }
        guard result == .loaded else { return result }
        // The gates. A check that fails keeps its last known answer rather
        // than switching the gate off; register_for_clinic enforces both
        // anyway, and its refusal reopens the step (`reopen`). Each answer is
        // dropped if a sign-out happened while it was asked.
        if let accepted = try? await ProfileRepository.myWaiverAccepted(), started == generation { waiverAccepted = accepted }
        if let consent = try? await PaymentsRepository.myCardConsent(), started == generation { cardConsent = consent }
        if let required = try? await PaymentsRepository.cardStepRequired(), started == generation { cardsRequired = required }
        // The required-update gate. Unlike the gates above, a failed read
        // does not keep its last answer: it opens the app.
        let minimum = try? await ProfileRepository.minAppVersion()
        // Written only when it changes: RootView reads it, and an
        // @Observable write redraws the root even with the same value.
        let required = AppVersion.updateRequired(current: AppVersion.bundleVersion, minimum: minimum)
        if started == generation, required != updateRequired { updateRequired = required }
        guard started == generation else { return .superseded }
        // Which version this account runs, for Tara's count before a
        // minimum is raised. Fire and forget: never waited on, never shown.
        if let version = AppVersion.bundleVersion {
            let build = AppVersion.bundleBuild
            Task.detached(priority: .background) {
                try? await ProfileRepository.reportAppVersion(version, build: build)
            }
        }
        saveSnapshot()
        return result
    }

    /// Applies one fetch of the account and its players. Separate from the
    /// network so the rule is testable: a failure keeps everything; a
    /// successful answer with no row clears it.
    @discardableResult
    func apply(_ fetched: Result<(account: Account?, players: [PlayerProfile]), Error>) -> ProfileLoad {
        apply(fetched, from: generation)
    }

    @discardableResult
    func apply(_ fetched: Result<(account: Account?, players: [PlayerProfile]), Error>, from started: Int) -> ProfileLoad {
        // Started before a sign-out: the answer is the previous person's.
        guard started == generation else { return .superseded }
        switch fetched {
        case .failure(let error):
            return .failed(RequestFailure(error))
        case .success(let found):
            account = found.account
            players = found.players
            // The account's adult, never a child that happened to come first.
            activePlayer = Self.me(in: found.players)
            foregroundThrottle.recordLoad()
            return found.account == nil ? .noProfile : .loaded
        }
    }

    /// The server refused a registration for a gate this phone thought was
    /// passed (a new waiver version, a check that failed at launch, a card
    /// removed, payments switched on since). Reopen the step instead of only
    /// saying so: WaiverView's promise, and decision 0013 §4.
    /// `policy`: the card step's sentence (juniors' sessions pass .juniors).
    func reopen(_ gate: Gate, policy: CardPolicy = .clinics) async {
        if gate != .waiver { cardStepPolicy = policy }
        switch gate {
        case .waiver:
            // The waiver opens on false (admins are exempt there, and
            // the server never asks them), for a parent who does not play
            // too, now that the server has asked (question 191).
            waiverAccepted = false
            waiverAskRequested = true
        case .card:
            // Fresh card summary and payments switches; the card step opens if
            // they say a card is due.
            await settle(await loadProfile())
            if cardStepDue { cardAskRequested = true }
        case .cardDeclined:
            // The server just said the card is declined: fresh account (its
            // code for Profile), then the step, unless the reload shows the
            // decline already cleared (a card saved meanwhile).
            await settle(await loadProfile())
            if account?.isCardDeclined == true { cardChangeRequested = true }
        }
    }

    /// The app came back to the front (RootView's scenePhase). Refresh who
    /// this is and the gates, so a waiver version or a membership change Tara
    /// made while the app slept shows without a relaunch; or, on the
    /// load-failed screen, try again on its own.
    func returnedToForeground() async {
        switch phase {
        case .signedIn:
            guard foregroundThrottle.shouldReload() else { return }
            // The server may have ended this session while the app slept
            // (signed out elsewhere, or the account deleted): settle signs
            // out then, and a row gone with the sign-in still here finishes
            // sign-up, rather than an app with nobody in it.
            await settle(await loadProfile())
        case .loadFailed:
            await restore()
        case .loading, .signedOut, .needsProfile:
            break
        }
    }

    func signIn(email: String, password: String) async {
        authError = nil
        await leaving?.value
        do {
            // Trimmed: iOS autofill often leaves a trailing space, and the
            // server then answers "That email or password didn't work." to a
            // member with the right password (review, 2026-10-04).
            try await requestSignIn(email.trimmingCharacters(in: .whitespacesAndNewlines), password)
        } catch {
            authError = Self.friendly(error)
            return
        }
        // Someone who signed up before the profile screen existed, or who quit
        // partway through it, still has no profile and is sent to finish it.
        // A load that failed is not that, and goes to Try again instead.
        await settle(await loadProfile())
    }

    /// Creates the auth user only. The `accounts` and `players` rows are written
    /// by `completeProfile` on the next screen, because they need a real name
    /// and `accounts.first_name` is NOT NULL.
    func signUp(email: String, password: String) async {
        authError = nil
        await leaving?.value
        do {
            try await supabase.auth.signUp(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            phase = .needsProfile
        } catch {
            authError = Self.friendly(error)
        }
    }

    /// Finishes sign-up by creating the profile rows, then reloads so screens
    /// have an identity. Stays on `.needsProfile` if it fails: landing in the
    /// app without a profile is the exact dead end this replaces.
    func completeProfile(
        firstName: String,
        lastName: String,
        phone: String?,
        isMember: Bool,
        adultRating: Double?,
        levelNote: String? = nil,
        gender: String? = nil
    ) async -> Bool {
        authError = nil
        do {
            let player = try await ProfileRepository.createMyAccount(
                firstName: firstName,
                lastName: lastName,
                phone: phone,
                isMember: isMember,
                adultRating: adultRating,
                levelNote: levelNote
            )
            // The answer from the same form (decision 0044). If it does not
            // save, the one-time question asks again before Home: nothing is
            // lost, so the profile is not held back for it.
            if let gender { try? await ProfileRepository.setMyGender(player: player, gender: gender) }
            let load = await loadProfile()
            if load == .superseded { return false }   // signed out meanwhile
            if case .failed(let failure) = load {
                // Saved, most likely, but not read back. Continue again is
                // safe: create_my_account is idempotent.
                authError = failure.line ?? "Your profile didn't save."
                return false
            }
            guard account != nil, activePlayer != nil else {
                // The RPC returned without error but the rows are not readable.
                // Report it rather than proceeding into a broken session: this
                // silent-success case IS the bug being fixed.
                authError = "Your profile didn't save."
                return false
            }
            phase = .signedIn
            return true
        } catch {
            authError = Self.friendly(error)
            return false
        }
    }

    /// The one-time gender question (decision 0044). Saves the answer, then
    /// reloads so the gate closes and the clinic list is the right one. A
    /// refusal for an answer already on file (another phone, or Tara) is
    /// settled by the same reload.
    func answerGender(_ gender: String) async -> Bool {
        guard let player = activePlayer else { return false }
        authError = nil
        do {
            try await ProfileRepository.setMyGender(player: player.id, gender: gender)
        } catch {
            if !String(describing: error).says("gender_already_set") {
                authError = Self.friendly(error)
                return false
            }
        }
        let load = await loadProfile()
        if case .failed(let failure) = load {
            authError = failure.line ?? "Something went wrong. Please try again."
            return false
        }
        return load == .loaded
    }

    /// Email a password-reset link. The link lands on the web admin's
    /// reset.html, which is where the new password is chosen — one page serves
    /// both clients. Same wording on success and on "no such account", on
    /// purpose: confirming which emails exist is an enumeration leak.
    func sendPasswordReset(email: String) async -> Bool {
        authError = nil
        guard !email.trimmingCharacters(in: .whitespaces).isEmpty else {
            authError = "Type your email above first."
            return false
        }
        do {
            try await supabase.auth.resetPasswordForEmail(
                email.trimmingCharacters(in: .whitespaces),
                redirectTo: AppEnv.passwordResetURL)
            return true
        } catch {
            authError = Self.resetFriendly(error)
            return false
        }
    }

    /// Sign out of this phone only: the person's other phones, and Tara's
    /// laptop, stay signed in. The sign-in screen shows first, because on bad
    /// signal the two requests can take seconds; each gets `signOutLimit`,
    /// and a sign-in meanwhile waits for them (`leaving`). If the app is
    /// closed before they end, the next launch finishes (`EndedLogin`).
    func signOut() async {
        EndedLogin.mark(supabase.auth.currentSession)
        let hold = BackgroundHold("sign-out")
        defer { hold.end() }
        // Anything in flight now belongs to the person leaving.
        generation &+= 1
        NotificationRouter.shared.reset()
        forgetIdentity()
        loadFailureLine = nil
        phase = .signedOut
        let before = leaving
        let work = Task {
            await before?.value
            await clearThisPhone()
            // While the session still exists: the server needs it.
            let unregister = unregisterPhone
            if await !Self.finishes(within: Self.signOutLimit, unregister) {
                stopReceiving()
            }
            // The stored session goes before the request is sent, so stopping
            // the request early still leaves this phone signed out.
            _ = await Self.finishes(within: Self.signOutLimit) {
                try? await supabase.auth.signOut(scope: .local)
                return true
            }
            // Again now the session is gone: a count fetched before that
            // could have put the number back on the icon.
            PushRegistrar.shared.clearBadge()
            generation &+= 1
        }
        leaving = work
        await work.value
    }

    /// What this phone holds of the person leaving: reminders, what the app
    /// last showed them, and their notifications. Shared by Sign out and by a
    /// session the server ended, which keeps a tap waiting for the sign-in.
    private func clearThisPhone() async {
        SnapshotStore.shared.removeAll()
        ClinicPhotoRepository.forgetAll()
        PushRegistrar.shared.clearNotifications()
        await RegistrationReminders.removeAll()
    }

    /// The sign-out still running, if any.
    @ObservationIgnored private var leaving: Task<Void, Never>?
    private static let signOutLimit: Duration = .seconds(5)
    /// True when the server forgot this phone. A test replaces it.
    @ObservationIgnored var unregisterPhone: @Sendable () async -> Bool = {
        await PushRegistrar.shared.unregisterForSignOut()
    }
    /// This phone stops taking alerts by itself. A test replaces it.
    @ObservationIgnored var stopReceiving: () -> Void = { PushRegistrar.shared.stopReceiving() }
    /// A test replaces it.
    @ObservationIgnored var requestSignIn: @Sendable (_ email: String, _ password: String) async throws -> Void = {
        try await supabase.auth.signIn(email: $0, password: $1)
    }

    /// The work's own answer, or false once `limit` has passed. The work is
    /// cancelled then and not waited for: a request stops with its task, but
    /// supabase-swift refreshing an expired login does not (`LoginStorage`
    /// drops what that brings back).
    nonisolated static func finishes(within limit: Duration, _ work: @escaping @Sendable () async -> Bool) async -> Bool {
        let (answers, answer) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let running = Task { answer.yield(await work()) }
        let timer = Task { try? await Task.sleep(for: limit); answer.yield(false) }
        defer { running.cancel(); timer.cancel() }
        for await first in answers { return first }
        return false
    }

    /// A failed password reset. GoTrue's reset-email limit is hourly, so it
    /// must not say "a minute" the way the request limit does.
    nonisolated static func resetFriendly(_ error: Error) -> String {
        if RequestFailure.isEmailRateLimit(error) { return "Too many reset emails. Try again later." }
        return friendly(error)
    }

    /// The line an auth screen shows for a failed sign-in, sign-up, profile
    /// save or reset. What the request met is read first, by code: no answer
    /// or a rate limit says so before any text is looked at, because an
    /// offline error's text has no word "network" in it and a certificate
    /// error's text says "invalid" (MVP audit items 9 and 15).
    nonisolated static func friendly(_ error: Error) -> String {
        if let line = RequestFailure(error).line { return line }
        let raw = error.localizedDescription
        let full = String(describing: error)
        // GoTrue states the password rule itself ("Password should be at
        // least 6 characters."); show that sentence rather than a generic
        // line. TestFlight, 2026-09-22: a weak password read "Something went
        // wrong", which told the person nothing they could act on.
        if full.localizedCaseInsensitiveContains("weak_password") || raw.localizedCaseInsensitiveContains("password should") {
            if let range = raw.range(of: "Password should[^.]*\\.", options: .regularExpression) {
                return String(raw[range])
            }
            return "Password should be at least 6 characters."
        }
        if full.localizedCaseInsensitiveContains("already registered") || raw.localizedCaseInsensitiveContains("already registered") {
            return "That email already has an account. Sign in instead."
        }
        if raw.localizedCaseInsensitiveContains("invalid") { return "That email or password didn't work." }
        return "Something went wrong. Please try again."
    }
}
