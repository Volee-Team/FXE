//
//  Repositories.swift
//  FXETennis
//
//  Every Supabase read and write goes through here. Views do not call the
//  client directly. Two reasons: one place to change if a view or RPC changes,
//  and one place a reviewer can confirm the client never touches a hidden table.
//
//  Convention: repositories are stateless enums of `static` async funcs. State
//  lives in view models.
//

import Foundation
import Supabase

// MARK: - RPC parameter encodables

/// Register with the note for Tara (decision 0039). A nil note is left out
/// of the JSON, and the server's default (no note) applies.
private struct RegisterParams: Encodable {
    let p_clinic: UUID
    let p_player: UUID
    let p_note: String?
}
/// Changing or clearing the note: blank clears it on the server, so the
/// argument is always sent (an omitted one would find no function).
private struct NoteParams: Encodable {
    let p_registration: UUID
    let p_note: String
}
private struct RegistrationParam: Encodable {
    let p_registration: UUID
}
private struct CancelParams: Encodable {
    let p_registration: UUID
    let p_note: String?
}
private struct RespondParams: Encodable {
    let p_registration: UUID
    let p_accept: Bool
}

// MARK: - Clinics

enum ClinicRepository {

    /// Every published or canceled clinic, soonest first. The month-ahead
    /// schedule filters this list by date in the view model; the server sends
    /// the whole published set, which is small.
    /// Published clinics from now to five weeks out. The view already drops
    /// finished clinics (the 2026-08-28 floor); this is the other edge, so a
    /// season Tara publishes in bulk does not become one endless scroll. Five
    /// weeks is this week plus a month, which is as far ahead as registration
    /// windows make anything actionable (decision 0001).
    /// One clinic, for a notification that names it. nil once it has ended:
    /// the view drops finished clinics, so there is nothing to open.
    static func clinic(id: UUID) async throws -> ClinicPublic? {
        let rows: [ClinicPublic] = try await supabase
            .from("clinics_public")
            .select()
            .eq("id", value: id)
            .execute()
            .value
        return rows.first
    }

    /// Particular clinics by id: the ones a player holds a spot in beyond
    /// `upcoming()`'s five-week edge. `clinics_public` still decides what a
    /// player may see; asking by id reveals nothing it would not list.
    static func clinics(ids: [UUID]) async throws -> [ClinicPublic] {
        guard !ids.isEmpty else { return [] }
        return try await supabase
            .from("clinics_public")
            .select()
            .in("id", values: ids)
            .order("starts_at", ascending: true)
            .execute()
            .value
    }

    /// Every clinic starting past `upcoming()`'s five-week edge. The caller
    /// keeps the ones the player holds. Asked by date, not by id: every
    /// finished clinic a player ever held used to go into an id list on the
    /// URL, which grows with history until the gateway refuses it (audit
    /// 2026-10-12). Clinics that far out are few; finished ones are never
    /// listed by clinics_public at all.
    static func beyondHorizon() async throws -> [ClinicPublic] {
        let horizon = Calendar.current.date(byAdding: .day, value: 35, to: .now) ?? .now
        return try await supabase
            .from("clinics_public")
            .select()
            .gt("starts_at", value: ISO8601DateFormatter().string(from: horizon))
            .order("starts_at", ascending: true)
            .limit(200)
            .execute()
            .value
    }

    static func upcoming() async throws -> [ClinicPublic] {
        let horizon = Calendar.current.date(byAdding: .day, value: 35, to: .now) ?? .now
        return try await supabase
            .from("clinics_public")
            .select()
            .lte("starts_at", value: ISO8601DateFormatter().string(from: horizon))
            .order("starts_at", ascending: true)
            .execute()
            .value
    }

    static func messages(clinicId: UUID) async throws -> [ClinicMessage] {
        try await supabase
            .from("my_clinic_messages")
            .select()
            .eq("clinic_id", value: clinicId)
            .order("sent_at", ascending: true)
            .execute()
            .value
    }
}

// MARK: - Registrations

/// One row of my_past_clinics: a clinic that has ended, with only this
/// player's own outcome on it (feature review 09-02, decision 0012 §10).
struct PastClinic: Codable, Identifiable, Sendable {
    let registrationId: UUID
    let clinicId: UUID
    let name: String
    let startsAt: Date
    let endsAt: Date
    let durationMinutes: Int
    let category: String?
    let status: RegistrationStatus
    let noShow: Bool?
    let lateCancel: Bool?
    let priceCentsCharged: Int?
    let paid: Bool
    /// Tara canceled the clinic (20261013000001); nil from an older server.
    var clinicCanceled: Bool? = nil

    var id: UUID { registrationId }

    /// What Past says about this clinic. A clinic Tara canceled says so,
    /// whatever was held (audit 2026-10-12: it read "Played, $18").
    var outcome: String {
        if clinicCanceled == true { return "Canceled" }
        if status == .canceled { return lateCancel == true ? "Canceled late" : "Canceled" }
        if noShow == true { return "No-show" }
        if let cents = priceCentsCharged { return "Played, \(cents.centsAsPrice)" }
        return "Played"
    }

    /// Red for anything not played; green for a clinic played.
    var outcomeIsPlayed: Bool { outcome.hasPrefix("Played") }

    enum CodingKeys: String, CodingKey {
        case name, category, status, paid
        case registrationId = "registration_id"
        case clinicId = "clinic_id"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case durationMinutes = "duration_minutes"
        case noShow = "no_show"
        case lateCancel = "late_cancel"
        case priceCentsCharged = "price_cents_charged"
        case clinicCanceled = "clinic_canceled"
    }
}

enum RegistrationRepository {

    /// Finished clinics I was part of, newest first.
    static func past() async throws -> [PastClinic] {
        try await supabase
            .from("my_past_clinics")
            .select()
            .order("starts_at", ascending: false)
            .limit(40)
            .execute()
            .value
    }

    static func mine() async throws -> [MyRegistration] {
        try await supabase
            .from("my_registrations")
            .select()
            .execute()
            .value
    }

    /// Register the given player for a clinic. The server decides You're In! vs
    /// Player Pool vs rejection; we just relay the outcome.
    @discardableResult
    static func register(clinicId: UUID, playerId: UUID, note: String? = nil) async throws -> MyRegistration {
        try await supabase
            .rpc("register_for_clinic", params: RegisterParams(p_clinic: clinicId, p_player: playerId, p_note: note))
            .single()
            .execute()
            .value
    }

    /// Changes or clears (blank) her note to Tara until the clinic starts.
    static func setNote(registrationId: UUID, note: String) async throws {
        try await supabase
            .rpc("set_my_registration_note", params: NoteParams(p_registration: registrationId, p_note: note))
            .execute()
    }

    /// `note` is the player's own message with a late cancel, optional
    /// (decision 0013); nil otherwise.
    static func cancelRegistration(registrationId: UUID, note: String? = nil) async throws {
        try await supabase
            .rpc("cancel_registration", params: CancelParams(p_registration: registrationId, p_note: note))
            .execute()
    }

    /// Whether this player's one courtesy late cancellation per 90 days is
    /// still available (decision 0012). Decides which sentence the cancel
    /// sheet shows; the server applies it regardless of what the screen said.
    static func myCourtesyAvailable(player: UUID) async throws -> Bool {
        struct P: Encodable { let p_player: UUID }
        let value: Bool = try await supabase.rpc("my_courtesy_available", params: P(p_player: player)).execute().value
        return value
    }

    /// Hours before a clinic after which a cancellation costs the full fee.
    /// `app_settings.cancel_cutoff_hours`, 3 by Tara's word (decision 0013).
    static func cancelCutoffHours() async throws -> Int {
        let value: Int = try await supabase.rpc("cancel_cutoff_hours").execute().value
        return value
    }

    static func leavePool(registrationId: UUID) async throws {
        try await supabase
            .rpc("leave_pool", params: RegistrationParam(p_registration: registrationId))
            .execute()
    }

    /// Ask Tara to fit a player into a clinic whose registration has closed.
    ///
    /// Returns a `late_requests` row, not a registration. The server enforces
    /// every clause of Tara's condition ("assuming there is space and it isn't
    /// full"): inside the closed window, before the clinic starts, not full, and
    /// the caller owns the player. See `20260827000002_late_requests.sql`.
    @discardableResult
    static func requestLateSpot(clinicId: UUID, playerId: UUID, message: String?) async throws -> UUID {
        struct P: Encodable {
            let p_clinic: UUID
            let p_player: UUID
            let p_message: String?
        }
        struct Row: Decodable { let id: UUID }
        let row: Row = try await supabase
            .rpc("request_late_spot", params: P(p_clinic: clinicId, p_player: playerId, p_message: message))
            .single()
            .execute()
            .value
        return row.id
    }

    static func respondToInvitation(registrationId: UUID, accept: Bool) async throws {
        try await supabase
            .rpc("respond_to_invitation", params: RespondParams(p_registration: registrationId, p_accept: accept))
            .execute()
    }
}

// MARK: - News

enum NewsRepository {
    static func all() async throws -> [NewsPost] {
        try await supabase
            .from("my_news")
            .select()
            .order("published_at", ascending: false)
            .execute()
            .value
    }

    static func markRead(newsId: UUID) async throws {
        struct P: Encodable { let p_news: UUID }
        try await supabase.rpc("mark_news_read", params: P(p_news: newsId)).execute()
    }
}

// MARK: - Profile

/// Tara's waiver text, one version at a time (decision 0013 §4).
struct Waiver: Codable, Sendable {
    let version: String
    let title: String
    let organizer: String
    let body: String

    struct Paragraph { let text: String; let isHeading: Bool }
    /// Her documents are headings and paragraphs, stored blank-line
    /// separated. A heading is a short line that is numbered ("1  Activities
    /// and Released Parties", the adult waiver) or ends without punctuation
    /// ("Emergency care", the junior waiver of 2026-12-02); a sentence always
    /// ends in punctuation. The adult waiver's headings are the same either way.
    var paragraphs: [Paragraph] {
        body.components(separatedBy: "\n\n").map { raw in
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let heading = t.count < 60 && (t.range(of: "^[0-9]+  ", options: .regularExpression) != nil || t == "Participant Acknowledgment" || t.hasPrefix("IMPORTANT NOTICE")
                || t.range(of: "[.:;!?,)]$", options: .regularExpression) == nil)
            return Paragraph(text: t, isHeading: heading)
        }.filter { !$0.text.isEmpty }
    }
}

enum ProfileRepository {
    /// The current waiver, or nil if none is published.
    static func currentWaiver() async throws -> Waiver? {
        let rows: [Waiver] = try await supabase.rpc("current_waiver").execute().value
        return rows.first
    }

    /// Whether this account has signed the current version.
    static func myWaiverAccepted() async throws -> Bool {
        let value: Bool = try await supabase.rpc("my_waiver_accepted").execute().value
        return value
    }

    /// The electronic signature: version, typed legal name, the build that
    /// showed the text. Email and time are recorded server-side.
    static func acceptWaiver(version: String, legalName: String, appVersion: String) async throws {
        struct P: Encodable { let p_version: String; let p_legal_name: String; let p_app_version: String }
        _ = try await supabase
            .rpc("accept_waiver", params: P(p_version: version, p_legal_name: legalName, p_app_version: appVersion))
            .execute()
    }

    /// The lowest app version allowed in (app_settings.min_app_version,
    /// 20261130000005), or nil when the row is missing.
    static func minAppVersion() async throws -> String? {
        struct Row: Decodable { let value: String }
        let rows: [Row] = try await supabase.from("app_settings").select("value")
            .eq("key", value: "min_app_version").execute().value
        return rows.first?.value
    }

    /// Records which version this account is running (report_app_version).
    static func reportAppVersion(_ version: String, build: String?) async throws {
        struct P: Encodable {
            let p_version: String
            let p_build: String?
            // Both keys written, null included: Swift's synthesized Encodable
            // omits a nil optional, and PostgREST then looks for a function
            // with fewer arguments and answers 404 (2026-09-01).
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(p_version, forKey: .p_version)
                try c.encode(p_build, forKey: .p_build)
            }
            enum CodingKeys: String, CodingKey { case p_version, p_build }
        }
        _ = try await supabase.rpc("report_app_version", params: P(p_version: version, p_build: build)).execute()
    }

    /// Account deletion (decision 0013 §5, App Store 5.1.1(v)). The edge
    /// function scrubs the person through delete_my_account() and removes the
    /// sign-in through Supabase's admin API; history stays. The caller signs
    /// out afterwards.
    static func deleteMyAccount() async throws {
        _ = try await supabase.functions.invoke("delete-account")
    }

    /// This account's calendar-feed token (decision 0029), made on first use
    /// and the same every time after. The account is auth.uid() on the
    /// server, never a parameter.
    static func calendarFeedToken() async throws -> String {
        try await supabase.rpc("my_calendar_feed_token").execute().value
    }


    /// The players this account owns. For a member that is one row (themselves):
    /// RLS returns only the adult (decision 0057). An admin also gets their
    /// children's rows, which is why "me" is picked by kind, never by order
    /// (`SessionStore.me(in:)`, audit S1, 2026-12-21).
    ///
    /// The `.eq("account_id", ...)` is LOAD-BEARING and must not be removed as
    /// redundant. RLS on `players` is
    /// `(account_id = auth.uid() AND kind = 'adult') OR is_admin()`, so relying on the policy alone
    /// returns every player in the club **to an administrator**. This method
    /// feeds `SessionStore.activePlayer` via `SessionStore.me(in:)`, so without the
    /// filter Tara signs in and becomes an arbitrary other member: found on the
    /// simulator 2026-08-15, where signing in as tara@fxe.test produced "Good
    /// Morning, Maria!". She would have seen someone else's My Clinics and been
    /// able to register and cancel as them.
    ///
    /// The general shape, worth remembering: **an RLS policy written to also
    /// admit admins is not a substitute for a WHERE clause.** RLS bounds what a
    /// query *may* return, never what it *should*.
    static func myPlayers() async throws -> [PlayerProfile] {
        guard let uid = supabase.auth.currentUser?.id else { return [] }
        return try await supabase
            .from("players")
            .select()
            .eq("account_id", value: uid)
            .execute()
            .value
    }

    /// The player's one answer to the gender question (decision 0044).
    /// `set_my_gender` takes it once; repeating the same answer is a no-op,
    /// and a different one is refused (Tara changes it, from her Players tab).
    static func setMyGender(player: UUID, gender: String) async throws {
        struct P: Encodable { let p_player: UUID; let p_gender: String }
        _ = try await supabase
            .rpc("set_my_gender", params: P(p_player: player, p_gender: gender))
            .execute()
    }

    /// Create the caller's own `accounts` + adult `players` rows after auth
    /// sign-up, returning the new player id.
    ///
    /// This is the ONLY write path into `accounts`. `authenticated` has no
    /// INSERT on that table (revoked by 20260802000003) and there is no trigger
    /// on `auth.users`, both deliberately: see the header of
    /// `20260815000001_create_my_account.sql`. Until this existed, sign-up
    /// produced an auth user with no profile, and every downstream screen
    /// silently no-opped.
    ///
    /// Note what is NOT a parameter: the account id (it is `auth.uid()`), the
    /// email (read from `auth.users`), and the role (hard-coded to `member`).
    /// A client that could name any of those could impersonate or self-promote.
    /// Safe to call twice: the function is idempotent.
    static func createMyAccount(
        firstName: String,
        lastName: String,
        phone: String?,
        isMember: Bool,
        adultRating: Double?,
        levelNote: String? = nil
    ) async throws -> UUID {
        struct Params: Encodable {
            let p_first_name: String
            let p_last_name: String
            let p_phone: String?
            let p_is_member: Bool
            let p_adult_rating: Double?
            let p_level_note: String?
        }
        return try await supabase
            .rpc("create_my_account", params: Params(
                p_first_name: firstName,
                p_last_name: lastName,
                p_phone: phone,
                p_is_member: isMember,
                p_adult_rating: adultRating,
                p_level_note: levelNote
            ))
            .execute()
            .value
    }

    /// What Edit details writes to `players`. Both optionals are always sent,
    /// null included: synthesized Encodable omits a nil, which would keep the
    /// old rating for someone now "not playing", and the old note after she
    /// cleared it.
    struct PlayerPatch: Encodable {
        let first_name: String; let last_name: String; let adult_rating: Double?; let level_note: String?
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: K.self)
            try c.encode(first_name, forKey: .first_name)
            try c.encode(last_name, forKey: .last_name)
            try c.encode(adult_rating, forKey: .adult_rating)
            try c.encode(level_note, forKey: .level_note)
        }
        enum K: String, CodingKey { case first_name, last_name, adult_rating, level_note }
    }

    /// Edit the caller's own name, phone and rating. Two narrow UPDATEs on the
    /// exact columns `authenticated` holds column-level UPDATE for
    /// (20260802000003): first_name, last_name, phone on `accounts`;
    /// first_name, last_name, adult_rating on `players`. RLS scopes both rows
    /// to the caller. Membership is deliberately NOT here: it decides pricing
    /// and the head-start window, and after sign-up it is Tara's to correct
    /// (for-tara.md q5, hard rule 2).
    static func updateMyProfile(firstName: String, lastName: String, phone: String?, adultRating: Double?, levelNote: String?, player: UUID) async throws {
        guard let uid = supabase.auth.currentUser?.id else { return }
        struct AccountPatch: Encodable { let first_name: String; let last_name: String; let phone: String? }
        _ = try await supabase.from("accounts")
            .update(AccountPatch(first_name: firstName, last_name: lastName, phone: phone))
            .eq("id", value: uid)
            .execute()
        _ = try await supabase.from("players")
            .update(PlayerPatch(first_name: firstName, last_name: lastName, adult_rating: adultRating, level_note: levelNote))
            .eq("id", value: player)
            .execute()
    }

    /// Push address for THIS account on THIS phone (decision 0008). The
    /// account is auth.uid() inside the RPC; the token is the only argument.
    static func registerDevice(_ token: String) async throws {
        struct P: Encodable { let p_token: String; let p_platform: String }
        _ = try await supabase.rpc("register_device", params: P(p_token: token, p_platform: "ios")).execute()
    }

    static func unregisterDevice(_ token: String) async throws {
        struct P: Encodable { let p_token: String }
        _ = try await supabase.rpc("unregister_device", params: P(p_token: token)).execute()
    }

    /// The signed-in account row.
    static func myAccount() async throws -> Account? {
        guard let uid = supabase.auth.currentUser?.id else { return nil }
        let rows: [Account] = try await supabase
            .from("accounts")
            .select()
            .eq("id", value: uid)
            .execute()
            .value
        return rows.first
    }

    /// The club's payment line, from `payment_instructions()`. Tara's exact
    /// Zelle/Venmo wording, served from the DB so it changes without a release.
    static func paymentInstructions() async throws -> String {
        let value: String = try await supabase
            .rpc("payment_instructions")
            .execute()
            .value
        return value
    }
}

// MARK: - Notifications (the bell)

/// One row of `notifications`, as its owner sees it. The body was written by
/// the RPC that caused it (an invitation, a cancellation, a clinic message),
/// so the copy is already Tara's; this screen only lists it.
struct PlayerNotification: Codable, Identifiable, Sendable {
    let id: UUID
    let type: String
    let entityType: String?
    let entityId: UUID?
    let body: String
    let createdAt: Date
    let readAt: Date?

    var isUnread: Bool { readAt == nil }

    enum CodingKeys: String, CodingKey {
        case id, type, body
        case entityType = "entity_type"
        case entityId = "entity_id"
        case createdAt = "created_at"
        case readAt = "read_at"
    }
}

enum NotificationRepository {
    /// Newest first. RLS scopes the table to the caller's own rows, and the
    /// grant is SELECT plus UPDATE of `read_at` only (20260901000001).
    static func all(limit: Int = 50) async throws -> [PlayerNotification] {
        try await supabase
            .from("notifications")
            .select("id,type,entity_type,entity_id,body,created_at,read_at")
            .order("created_at", ascending: false)
            .limit(limit)
            .execute()
            .value
    }

    static func unreadCount() async throws -> Int {
        try await supabase
            .from("notifications")
            .select("id", head: true, count: .exact)
            .is("read_at", value: nil)
            .execute()
            .count ?? 0
    }

    private struct ReadStamp: Encodable { let read_at: Date }
    // `.minimal`, not the SDK's default `.representation`: returning the row
    // means RETURNING every column, and the push audit columns are not
    // client-readable (20260923000001), so the whole UPDATE would be refused.

    static func markRead(_ id: UUID) async throws {
        _ = try await supabase.from("notifications")
            .update(ReadStamp(read_at: Date()), returning: .minimal)
            .eq("id", value: id)
            .execute()
    }

    /// Everything up to `newest`, the first row on screen: one that landed
    /// since has not been seen. Two milliseconds over, because the server
    /// keeps microseconds and a Date sent back does not.
    static func markAllRead(upTo newest: Date) async throws {
        _ = try await supabase.from("notifications")
            .update(ReadStamp(read_at: Date()), returning: .minimal)
            .is("read_at", value: nil)
            .lte("created_at", value: newest.addingTimeInterval(0.002))
            .execute()
    }
}

// MARK: - Level approval (decision 0048)

enum LevelRepository {
    /// The player's own requests and approvals (RLS: own players, or Tara).
    static func mine(playerId: UUID) async throws -> [LevelApproval] {
        try await supabase
            .from("level_approvals")
            .select("player_id,level,status")
            .eq("player_id", value: playerId)
            .execute()
            .value
    }

    /// Ask Tara for clinics at this level. Does not register for anything.
    static func request(playerId: UUID, level: Double) async throws {
        struct P: Encodable { let p_player: UUID; let p_level: Double }
        try await supabase
            .rpc("request_level_approval", params: P(p_player: playerId, p_level: level))
            .execute()
    }
}
