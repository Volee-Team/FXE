//
//  AdminRepository.swift
//  FXETennis
//
//  Tara's side of the app. Same convention as Repositories.swift: stateless
//  enums of static async funcs, and views never touch the client directly.
//
//  WHY THIS EXISTS AND WHY IT IS ONLY UI
//  -------------------------------------
//  An audit on 2026-08-13 walked Tara's weekly workflow and found 1 of 11 steps
//  supported. Of the 10 that were not, EIGHT needed no backend at all: the RPCs
//  already existed, were granted to `authenticated`, and were covered by the SQL
//  probes. There was simply no screen calling them. So this file is deliberately
//  thin: it wires existing, already-tested server functions to a UI.
//
//  SECURITY NOTE. Nothing here is a privilege boundary. `is_admin()` is checked
//  server-side inside every one of these RPCs via `require_admin()`, and the
//  `clinics_admin` / `registrations_admin` views return ZERO ROWS to a
//  non-admin rather than raising. Hiding the tab is a courtesy to players, not
//  a control: a non-admin who reached these screens would see an empty list and
//  get an error from every action. Never let a UI check become the only check.
//

import Foundation
import Supabase

// MARK: - RPC parameter encodables

private struct RegistrationParam: Encodable { let p_registration: UUID }
/// `p_court` must be sent as an explicit JSON null when clearing a court.
/// Swift's synthesized Encodable OMITS a nil optional, which makes PostgREST
/// look for assign_court(p_registration) and answer 404 "function not found".
/// That 404 is indistinguishable from a missing deploy (see CLAUDE.md,
/// 2026-09-01), so the null is written by hand here.
struct AssignCourtParams: Encodable {
    let p_registration: UUID
    let p_court: Int?

    enum CodingKeys: String, CodingKey { case p_registration, p_court }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(p_registration, forKey: .p_registration)
        try c.encode(p_court, forKey: .p_court)
    }
}
private struct PlayerParam: Encodable { let p_player: UUID }
private struct NoteParams: Encodable { let p_player: UUID; let p_body: String }
private struct MembershipParams: Encodable { let p_player: UUID; let p_is_member: Bool }
private struct ActiveParams: Encodable { let p_player: UUID; let p_active: Bool }

/// `p_message` is left out when nil (synthesized Encodable), so a cancel
/// without a message is the one-argument call.
private struct CancelClinicParams: Encodable { let p_clinic: UUID; let p_message: String? }

private struct SetPaidParams: Encodable {
    let p_registration: UUID
    let p_paid: Bool
}
private struct MessageParams: Encodable {
    let p_clinic: UUID
    let p_audience: String
    let p_body: String
    /// Left out of the request when nil.
    let p_photo_paths: [String]?
}
private struct PlacePlayerParams: Encodable {
    let p_clinic: UUID
    let p_player: UUID
    let p_status: String
}
private struct SearchParams: Encodable {
    let p_query: String
    let p_include_inactive: Bool
}

// MARK: - Models the admin screens need

/// A clinic as Tara sees it: everything, including the two things players are
/// never shown (`internal_capacity` and any count).
struct ClinicAdmin: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let audience: String
    let category: String?
    let startsAt: Date
    let endsAt: Date
    let status: String
    let internalCapacity: Int?
    var memberPriceCents: Int?
    var nonmemberPriceCents: Int?
    /// Charge half (rain) is on (decision 0053).
    var rainHalf: Bool? = nil
    /// Private (decision 0062): listed only to who she invites or adds.
    /// Optional, so a server from before 20261130000003 still decodes.
    var isPrivate: Bool? = nil
    /// When sign-up opens, for members and for everyone, and when it closes.
    var memberOpensAt: Date? = nil
    var publicOpensAt: Date? = nil
    var closesAt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case id, name, audience, category, status
        case memberOpensAt = "member_opens_at"
        case publicOpensAt = "public_opens_at"
        case closesAt = "closes_at"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case internalCapacity = "internal_capacity"
        case memberPriceCents = "member_price_cents"
        case nonmemberPriceCents = "nonmember_price_cents"
        case rainHalf = "rain_half"
        case isPrivate = "is_private"
    }

    var isCanceled: Bool { status == "canceled" }
    var isDraft: Bool { status == "draft" }
}

/// One registration row on Tara's roster.
struct RegistrationAdmin: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let clinicId: UUID
    let playerId: UUID
    let status: RegistrationStatus
    let paid: Bool
    let courtNumber: Int?
    /// Decision 0012: Tara marks who did not come; the tap after the clinic
    /// charges them the full fee. Optional so older rows decode.
    let noShow: Bool?
    let lateCancel: Bool?
    let courtesyUsed: Bool?
    /// The note left with a late cancel, the player's own or Tara's.
    let cancelNote: String?
    /// The latest non-refund charge on this row (pending, processing,
    /// succeeded, failed), or nil when it was never charged.
    let chargeStatus: String?
    let hasCard: Bool?
    /// The player's private note to Tara, from Register (decision 0039).
    var playerNote: String? = nil
    /// Tara waived this late cancel's fee (question 106, decision 0040).
    var feeWaivedAt: Date? = nil
    /// What this person owes for the clinic, and whether Tara typed it
    /// (decision 0054, item 10). Optional: older servers do not send them.
    var priceCentsCharged: Int? = nil
    var priceSetByAdmin: Bool? = nil
    /// When the row was canceled, shown on the Canceled list (Tara,
    /// 2026-11-27: "can I see when or what time someone canceled").
    var canceledAt: Date? = nil

    enum CodingKeys: String, CodingKey {
        case id, status, paid
        case clinicId = "clinic_id"
        case playerId = "player_id"
        case courtNumber = "court_number"
        case noShow = "no_show"
        case lateCancel = "late_cancel"
        case courtesyUsed = "courtesy_used"
        case cancelNote = "cancel_note"
        case chargeStatus = "charge_status"
        case hasCard = "has_card"
        case playerNote = "player_note"
        case feeWaivedAt = "fee_waived_at"
        case priceCentsCharged = "price_cents_charged"
        case priceSetByAdmin = "price_set_by_admin"
        case canceledAt = "canceled_at"
    }

    /// A charge that is pending, processing or went through. The server's rule
    /// also frees a fee refunded in full (20260927100001); a row like that
    /// just keeps its controls hidden here, and the server stays the judge.
    var hasLiveCharge: Bool {
        ["pending", "processing", "succeeded"].contains(chargeStatus ?? "")
    }
}

/// A registration joined to the person it belongs to. The roster is useless
/// without names, and `registrations_admin` carries only ids.
struct RosterEntry: Identifiable, Sendable {
    let registration: RegistrationAdmin
    let player: PlayerProfile?

    var id: UUID { registration.id }

    var displayName: String {
        guard let p = player else { return "Unknown player" }
        return p.fullName
    }

    /// "3.5, Member", the two things Tara needs beside a name when she is
    /// choosing who to invite.
    var subtitle: String {
        guard let p = player else { return "" }
        var parts: [String] = []
        if let r = p.adultRating, let bucket = NTRPRating(rating: r) { parts.append(bucket.label) }
        parts.append(p.isMember ? "Member" : "Non-member")
        if let n = p.levelNote, !n.isEmpty { parts.append(n) }
        return parts.joined(separator: ", ")
    }

    /// A late cancel on the Canceled list: Tara's red flag, in her words
    /// (question 81, 2026-10-12: "a red flag or something that says 'late
    /// cancellation'"). The name stays on her list so she can decide later
    /// whether to charge. Nil for any other row.
    var lateLabel: String? {
        guard registration.status == .canceled, registration.lateCancel == true else { return nil }
        return "Late cancellation"
    }

    /// Tara waived the fee (question 106).
    var isFeeWaived: Bool { registration.feeWaivedAt != nil }

    /// Waive is offered on a late cancel with no charge pending, processing
    /// or taken (refund first); the server re-checks (admin_set_fee_waived).
    var canWaive: Bool {
        lateLabel != nil && registration.courtesyUsed != true && !registration.hasLiveCharge && !isFeeWaived
    }

    /// The player's note to Tara, quoted, on any row that has one.
    var playerNote: String? {
        guard let n = registration.playerNote?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty else { return nil }
        return "“\(n)”"
    }

    /// The note left with a late cancel, quoted, for the Canceled list.
    var lateNote: String? {
        guard lateLabel != nil, let n = registration.cancelNote?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty else { return nil }
        return "“\(n)”"
    }
}

/// The counts on one clinic's card. Admin only (hard rule 1).
struct RosterCounts: Equatable, Sendable {
    var youreIn = 0
    var guests = 0
    var pool = 0
    var responseNeeded = 0
    var unpaid = 0

    /// What the server counts against capacity (clinic_taken, decision 0052).
    var taken: Int { youreIn + guests }

    struct Row: Decodable, Sendable {
        let clinicId: UUID
        let status: RegistrationStatus
        let paid: Bool
        enum CodingKeys: String, CodingKey { case clinicId = "clinic_id", status, paid }
    }

    /// Every clinic asked about has an entry, all zeros when nobody is on it.
    static func tally(clinics: [UUID], rows: [Row], guests: [ClinicGuest]) -> [UUID: RosterCounts] {
        var out = Dictionary(clinics.map { ($0, RosterCounts()) }, uniquingKeysWith: { first, _ in first })
        for row in rows {
            switch row.status {
            case .in_:
                out[row.clinicId, default: .init()].youreIn += 1
                if !row.paid { out[row.clinicId, default: .init()].unpaid += 1 }
            case .pool: out[row.clinicId, default: .init()].pool += 1
            case .responseNeeded: out[row.clinicId, default: .init()].responseNeeded += 1
            case .canceled, .unknown: break
            }
        }
        for guest in guests { out[guest.clinicId, default: .init()].guests += 1 }
        return out
    }
}

/// Who a clinic message goes to. Mirrors the `message_audience` enum.
enum MessageAudience: String, CaseIterable, Identifiable, Sendable {
    case everyone
    case in_ = "in"
    case pool
    case responseNeeded = "response_needed"
    case unpaid

    var id: String { rawValue }

    /// The To menu's groups. Unpaid only while Zelle is a way to pay (decision
    /// 0005): with the card alone everyone reads unpaid until they are charged.
    static func offered(zelleAllowed: Bool) -> [MessageAudience] {
        allCases.filter { $0 != .unpaid || zelleAllowed }
    }

    /// Locked terminology. These are the words Tara uses, and CLAUDE.md forbids
    /// substituting synonyms.
    var label: String {
        switch self {
        case .everyone: return "Everyone"
        case .in_: return "You're In!"
        case .pool: return "Waitlist"
        case .responseNeeded: return "Response Needed"
        case .unpaid: return "Unpaid"
        }
    }
}

// MARK: - Repository

enum AdminRepository {

    /// Every clinic from the last week on, soonest first, drafts and canceled
    /// ones included. Bounded, because the server stops at 1000 rows and,
    /// oldest first, the ones it leaves out are next week's. Eight days covers
    /// the seven Manage shows (PastWeek).
    /// Every column (`*`), so the Private chip's `is_private` arrives when
    /// the server has it and a server without it still answers.
    static func currentClinics(now: Date = .now, from server: SupabaseClient = supabase) async throws -> [ClinicAdmin] {
        try await server
            .from("clinics_admin")
            .select("*")
            .gte("ends_at", value: now.addingTimeInterval(-8 * 24 * 3600))
            .order("starts_at", ascending: true)
            .execute()
            .value
    }

    /// Named clinics, however old: one that still owes a fee.
    static func clinics(ids: [UUID]) async throws -> [ClinicAdmin] {
        guard !ids.isEmpty else { return [] }
        return try await supabase
            .from("clinics_admin")
            .select("*")
            .in("id", values: ids)
            .execute()
            .value
    }

    /// How many are In, waiting and invited on each of these clinics, guests
    /// included, in a read or two however many clinics there are.
    static func rosterCounts(clinics ids: [UUID]) async throws -> [UUID: RosterCounts] {
        guard !ids.isEmpty else { return [:] }
        async let guests = guests(clinics: ids)
        let rows = try await rosterRows(clinics: ids)
        return RosterCounts.tally(clinics: ids, rows: rows, guests: try await guests)
    }

    /// Everyone on these clinics who is not canceled, however many.
    static func rosterRows(clinics ids: [UUID], from server: SupabaseClient = supabase) async throws -> [RosterCounts.Row] {
        var rows: [RosterCounts.Row] = []
        // A hundred ids at a time, because they travel in the web address.
        for start in stride(from: 0, to: ids.count, by: 100) {
            let some = Array(ids[start..<min(start + 100, ids.count)])
            var read = 0, total = 1
            // In pages: the server stops at 1000 rows without saying so.
            while read < total {
                let page: PostgrestResponse<[RosterCounts.Row]> = try await server
                    .from("registrations_admin")
                    .select("clinic_id,status,paid", count: .exact)
                    .in("clinic_id", values: some)
                    .neq("status", value: "canceled")
                    .order("id")
                    .range(from: read, to: read + 999)
                    .execute()
                if page.value.isEmpty { break }
                rows += page.value
                read += page.value.count
                total = page.count ?? 0
            }
        }
        return rows
    }

    /// Every registration on one clinic, canceled ones included.
    ///
    /// Canceled rows are deliberately fetched rather than filtered server-side:
    /// hard rule 4 is archive-never-delete, and the Developer Guide's Screen 14
    /// says "Keep canceled players visible to Tara. Show cancellation
    /// timestamp." The view decides what to show; the query does not decide for
    /// it.
    static func registrations(clinic: UUID) async throws -> [RegistrationAdmin] {
        try await supabase
            .from("registrations_admin")
            .select()
            .eq("clinic_id", value: clinic)
            .order("registered_at", ascending: true)
            .execute()
            .value
    }

    /// The player rows behind a set of registrations.
    ///
    /// One query for the whole roster rather than one per row: a 12-player
    /// clinic would otherwise be 12 round trips on a phone at a tennis court.
    /// An admin can read every player (`players_own` is
    /// `account_id = auth.uid() OR is_admin()`).
    static func players(ids: [UUID]) async throws -> [PlayerProfile] {
        guard !ids.isEmpty else { return [] }
        return try await supabase
            .from("players")
            .select()
            .in("id", values: ids)
            .execute()
            .value
    }

    /// Roster for one clinic, names attached, ordered the way Tara reads it:
    /// registration order, which is what makes Player Pool fair.
    static func roster(clinic: UUID) async throws -> [RosterEntry] {
        let regs = try await registrations(clinic: clinic)
        let people = try await players(ids: Array(Set(regs.map(\.playerId))))
        let byId = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
        return regs.map { RosterEntry(registration: $0, player: byId[$0.playerId]) }
    }

    // MARK: - Actions. Every one of these is an existing, probe-covered RPC.

    /// Tara's pick from the Waitlist (decision 0047). Before clinic day the
    /// player goes straight into You're In! and is told; on the day it is an
    /// invitation they accept. Never moves anyone else (hard rule 2).
    static func invite(registration: UUID) async throws {
        _ = try await supabase
            .rpc("invite_from_pool", params: RegistrationParam(p_registration: registration))
            .execute()
    }

    /// Withdraw an outstanding invitation, returning the player to Player Pool.
    static func cancelInvitation(registration: UUID) async throws {
        _ = try await supabase
            .rpc("cancel_invitation", params: RegistrationParam(p_registration: registration))
            .execute()
    }

    /// Cancel a clinic. The RPC flips status, stamps canceled_at, and notifies
    /// everyone in You're In!, the Player Pool and Response Needed; it raises
    /// already_canceled on a second call, so the UI never double-notifies.
    /// Archive, never delete (hard rule 4): the row and its registrations stay.
    /// `message`: Tara's own words, sent after "<clinic> (Tue Jan 12, 9:00 AM) has been canceled."
    /// and kept on the clinic's board. Blank means none (the server trims).
    static func cancelClinic(_ clinic: UUID, message: String? = nil) async throws {
        _ = try await supabase
            .rpc("cancel_clinic", params: CancelClinicParams(
                p_clinic: clinic,
                p_message: message.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }))
            .execute()
    }

    /// Decision 0012: only Tara marks a no-show, only on a You're In! row.
    static func setNoShow(registration: UUID, noShow: Bool) async throws {
        struct P: Encodable { let p_registration: UUID; let p_no_show: Bool }
        try await supabase.rpc("admin_set_no_show", params: P(p_registration: registration, p_no_show: noShow)).execute()
    }

    /// Who on this clinic owes a fee right now (20261002000001): the rows
    /// that get a Charge button. Empty while payments are off, before the
    /// clinic ends, and once everyone is charged or removed.
    static func feesDue(clinic: UUID) async throws -> [FeeDue] {
        struct P: Encodable { let p_clinic: UUID }
        return try await supabase.rpc("admin_fees_due", params: P(p_clinic: clinic)).execute().value
    }

    /// Tara's tap on one name (decision 0037): one pending ledger row for
    /// what that person owes, then stripe-charge sends it to Stripe. Returns
    /// Stripe's status for this fee ("succeeded", "failed", ...), or nil if
    /// Stripe has not answered yet; the roster reload shows it either way.
    /// Only the queueing can fail the tap: once the fee is queued it is owed
    /// to Stripe, and a stripe-charge that cannot be reached leaves it
    /// pending for the next call, so the row reads Processing, not an error.
    @discardableResult
    static func chargePlayer(registration: UUID) async throws -> String? {
        struct P: Encodable { let p_registration: UUID }
        struct Queued: Decodable { let payment_id: UUID }
        let queued: Queued = try await supabase.rpc("admin_charge_player", params: P(p_registration: registration)).execute().value
        let settled: StripeChargeAnswer? = try? await supabase.functions.invoke("stripe-charge", options: .init(method: .post))
        return settled?.processed?[queued.payment_id.uuidString.lowercased()]
    }

    /// Waives (or restores) a late cancel's fee (question 106, decision 0040).
    static func setFeeWaived(registration: UUID, waived: Bool) async throws {
        struct P: Encodable { let p_registration: UUID; let p_waived: Bool }
        _ = try await supabase.rpc("admin_set_fee_waived", params: P(p_registration: registration, p_waived: waived)).execute()
    }

    /// Tara records a late cancellation for someone who told her (a text an
    /// hour before). You're In! to Canceled, late, with an optional note; the
    /// server refuses before the cutoff, once charged, or on a canceled clinic
    /// (20260927100002). Tells nobody.
    static func markLateCancel(registration: UUID, note: String?) async throws {
        struct P: Encodable {
            let p_registration: UUID
            let p_note: String?
            enum CodingKeys: String, CodingKey { case p_registration, p_note }
            // An explicit null, never an omitted key: PostgREST picks the
            // function by argument names (see AssignCourtParams above).
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(p_registration, forKey: .p_registration)
                try c.encode(p_note, forKey: .p_note)
            }
        }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try await supabase
            .rpc("admin_mark_late_cancel", params: P(p_registration: registration, p_note: (trimmed?.isEmpty ?? true) ? nil : trimmed))
            .execute()
    }

    /// Per clinic that ended (or took a fee): how many can still be charged
    /// (20260927100003).
    static func moneyClinics() async throws -> [MoneyClinic] {
        try await supabase.rpc("admin_money_clinics").execute().value
    }

    /// Cards whose charge failed and has not gone through since, and that
    /// Tara has not marked Resolved (money_rows calls those 'resolved').
    static func moneyDeclined() async throws -> [MoneyDecline] {
        try await supabase.rpc("admin_money_declined").execute().value
    }

    /// Tara's Resolved on a declined card she will not chase (decision 0024,
    /// question 83): it leaves her Action Needed and the Declined figures,
    /// the ledger keeps the charge, and the player's card stays declined.
    /// Refused with decline_not_open if the charge went through, or was
    /// resolved, meanwhile (hard rule 3).
    static func resolveDecline(payment: UUID) async throws {
        struct P: Encodable { let p_payment: UUID }
        _ = try await supabase.rpc("admin_resolve_decline", params: P(p_payment: payment)).execute()
    }

    /// Open chargebacks on card payments (admin_money_disputes,
    /// 20260928200001), soonest respond-by first. Tara answers them in Stripe.
    static func moneyDisputes() async throws -> [MoneyDispute] {
        try await supabase.rpc("admin_money_disputes").execute().value
    }

    /// Every held charge, however old (the laptop's ledger shows 50 rows;
    /// a held one slid off it within days, audit 2026-10-12).
    static func heldCharges() async throws -> [HeldCharge] {
        try await supabase
            .from("payments_ledger")
            .select("id,amount_cents,first_name,last_name,clinic_name,clinic_starts_at")
            .eq("status", value: "processing")
            .in("failure_reason", values: ["retry_window_passed", "idempotency_error"])
            .order("created_at", ascending: true)
            .execute()
            .value
    }

    /// What Tara found in Stripe: "succeeded" or "canceled".
    static func resolveHeld(payment: UUID, outcome: String) async throws {
        struct P: Encodable { let p_payment: UUID; let p_outcome: String }
        _ = try await supabase.rpc("admin_resolve_held_payment", params: P(p_payment: payment, p_outcome: outcome)).execute()
    }

    /// Whether the Zelle/Venmo path exists (app_settings.zelle_allowed).
    /// False since decision 0013: the card is the only way to pay, so the
    /// Paid toggle and the unpaid reminder are not rendered.
    static func zelleAllowed() async throws -> Bool {
        let value: Bool = try await supabase.rpc("zelle_allowed").execute().value
        return value
    }

    /// The Paid checkbox (Zelle only). It records a payment and moves no money
    /// (decision 0003).
    static func setPaid(registration: UUID, paid: Bool) async throws {
        _ = try await supabase
            .rpc("set_paid", params: SetPaidParams(p_registration: registration, p_paid: paid))
            .execute()
    }

    /// Court 1-5, or nil for no court. This is Tara's court sheet: the value
    /// is hers to change at any time and it is not a state transition, so the
    /// RPC is an unconditional last-write-wins update by design
    /// (docs/web-admin.md section 4).
    static func assignCourt(registration: UUID, court: Int?) async throws {
        _ = try await supabase
            .rpc("assign_court", params: AssignCourtParams(p_registration: registration, p_court: court))
            .execute()
    }

    /// Put a player straight into a clinic without them using the app.
    ///
    /// Tara asked for this in `for-tara.md` question 3: "Someone calls you, or
    /// grabs you at the club." Answer was yes, and she wanted it in week one.
    static func place(clinic: UUID, player: UUID, status: RegistrationStatus = .in_) async throws {
        _ = try await supabase
            .rpc("place_player", params: PlacePlayerParams(
                p_clinic: clinic, p_player: player, p_status: status.rawValue
            ))
            .execute()
    }

    /// Message one audience on a clinic. Push only, never a duplicate email,
    /// and the message stays on the clinic page for that audience
    /// (decision 0005).
    /// `photos`: names from ClinicPhotoRepository.upload. With none the request
    /// is the one from before there were photos.
    static func sendMessage(clinic: UUID, audience: MessageAudience, body: String, photos: [String] = [],
                            to server: SupabaseClient = supabase) async throws {
        _ = try await server
            .rpc("send_clinic_message", params: MessageParams(
                p_clinic: clinic, p_audience: audience.rawValue, p_body: body,
                p_photo_paths: photos.isEmpty ? nil : photos
            ))
            .execute()
    }

    /// One player, in Tara's own words (admin_message_player, 20261107000002).
    /// With a clinic it stays on that clinic's page for that player alone;
    /// without one (the Players tab) it is a notification only. Tara,
    /// 2026-11-06: "Allow me to send a message to anyone whenever they are".
    static func messagePlayer(_ player: UUID, body: String, clinic: UUID?) async throws {
        struct P: Encodable {
            let p_player: UUID
            let p_body: String
            let p_clinic: UUID?
            enum CodingKeys: String, CodingKey { case p_player, p_body, p_clinic }
            // An explicit null: PostgREST picks the function by argument names.
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(p_player, forKey: .p_player)
                try c.encode(p_body, forKey: .p_body)
                try c.encode(p_clinic, forKey: .p_clinic)
            }
        }
        try await supabase
            .rpc("admin_message_player", params: P(p_player: player, p_body: body, p_clinic: clinic))
            .execute()
    }

    /// Everyone on the app, or only members, or only non-members
    /// (admin_message_everyone, 20261130000006). John, 2026-11-30. A
    /// notification to each account, once; returns how many were told.
    static func messageEveryone(_ audience: EveryoneAudience, body: String) async throws -> Int {
        struct P: Encodable { let p_audience: String; let p_body: String }
        return try await supabase
            .rpc("admin_message_everyone", params: P(p_audience: audience.rawValue, p_body: body))
            .execute()
            .value
    }

    /// How many accounts Message everyone would reach, for the confirmation
    /// (admin_everyone_count). The same rule the send uses.
    static func everyoneCount(_ audience: EveryoneAudience) async throws -> Int {
        struct P: Encodable { let p_audience: String }
        return try await supabase
            .rpc("admin_everyone_count", params: P(p_audience: audience.rawValue))
            .execute()
            .value
    }

    /// Invite anyone, not only the Waitlist (admin_invite_player,
    /// 20261107000002): always an invitation they accept, never a placement.
    static func invitePlayer(clinic: UUID, player: UUID) async throws {
        struct P: Encodable { let p_clinic: UUID; let p_player: UUID }
        _ = try await supabase
            .rpc("admin_invite_player", params: P(p_clinic: clinic, p_player: player))
            .execute()
    }

    /// One tap, one reminder to everyone in You're In! who has not paid. The
    /// body is built from things Tara owns: the clinic name, its date, and her
    /// own payment line (`payment_instructions()`). The connective words are
    /// ours and sit in docs/copy-review.md until Alex ticks them. Audience
    /// 'unpaid' is resolved server-side, so the recipient list is the database's,
    /// not this screen's. Web admin sends the identical sentence.
    static func remindUnpaid(clinic: ClinicAdmin) async throws {
        // Tara's payment line has no closing period; give it one so the sentences read.
        var paymentLine = try await ProfileRepository.paymentInstructions().trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = paymentLine.last, !".!?".contains(last) { paymentLine += "." }
        let when = clinic.startsAt.formatted(date: .abbreviated, time: .shortened)
        let body = "Just a reminder that \(clinic.name) (\(when)) hasn't been paid yet. \(paymentLine) Thanks!"
        try await sendMessage(clinic: clinic.id, audience: .unpaid, body: body)
    }

    // MARK: - Player directory (20260902000002)
    //
    // Everything Tara does to a PERSON rather than a registration. Notes are
    // one of the nine hidden facts: read and written only through admin-only
    // RPCs, never through a view a player could reach.

    static func playerNote(_ player: UUID) async throws -> String {
        try await supabase
            .rpc("admin_player_note", params: PlayerParam(p_player: player))
            .execute()
            .value
    }

    static func setPlayerNote(_ player: UUID, body: String) async throws {
        _ = try await supabase
            .rpc("admin_set_player_note", params: NoteParams(p_player: player, p_body: body))
            .execute()
    }

    /// Membership is self-reported at sign-up; this is Tara's correction
    /// (for-tara.md question 5). It decides the head-start window and the rate.
    static func setMembership(_ player: UUID, isMember: Bool) async throws {
        _ = try await supabase
            .rpc("admin_set_membership", params: MembershipParams(p_player: player, p_is_member: isMember))
            .execute()
    }

    static func setActive(_ player: UUID, isActive: Bool) async throws {
        _ = try await supabase
            .rpc("set_player_active", params: ActiveParams(p_player: player, p_active: isActive))
            .execute()
    }

    /// Forgiving name search. "Ann" returns Anna, Ann, Annette and Joann, per
    /// the guide's Screen 19.
    static func searchPlayers(_ query: String, includeInactive: Bool = false) async throws -> [PlayerSearchResult] {
        try await supabase
            .rpc("search_players", params: SearchParams(p_query: query, p_include_inactive: includeInactive))
            .execute()
            .value
    }

    // MARK: - Player history (20260928800001, decision 0027 §1)
    //
    // Admin only in Postgres: require_admin() is the first line of
    // admin_player_history, so a member gets not_authorized, never a count.

    /// The history of several players in ONE call: the Player Pool of one
    /// clinic. The function answers for every player; the filter on its
    /// result keeps the answer to the people on screen, far under
    /// PostgREST's row cap.
    static func playerHistory(players ids: [UUID]) async throws -> [PlayerHistory] {
        guard !ids.isEmpty else { return [] }
        return try await supabase
            .rpc("admin_player_history", params: HistoryParams(p_player: nil))
            .in("player_id", values: ids)
            .execute()
            .value
    }

    /// One player's history, for their page. Nil only for an id that is no player.
    static func playerHistory(player: UUID) async throws -> PlayerHistory? {
        let rows: [PlayerHistory] = try await supabase
            .rpc("admin_player_history", params: HistoryParams(p_player: player))
            .execute()
            .value
        return rows.first
    }
}

/// `p_player` is sent as an explicit JSON null for "every player", never an
/// omitted key: PostgREST picks the function by argument names (see
/// AssignCourtParams above).
private struct HistoryParams: Encodable {
    let p_player: UUID?

    enum CodingKeys: String, CodingKey { case p_player }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(p_player, forKey: .p_player)
    }
}

/// A player's "can I still get in?" ask, waiting on Tara (20260827000002).
struct LateRequest: Codable, Identifiable, Sendable {
    let id: UUID
    let clinicId: UUID
    let playerId: UUID
    let message: String?
    let status: String
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, message, status
        case clinicId = "clinic_id"
        case playerId = "player_id"
        case createdAt = "created_at"
    }
}

/// One unread thing addressed to the admin: a cancellation, a decline, an
/// acceptance. The body is written server-side and already names the player.
struct AdminNotice: Codable, Identifiable, Sendable {
    let id: UUID
    let type: String
    let body: String
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, type, body
        case createdAt = "created_at"
    }
}

extension AdminRepository {

    /// Pending late requests, oldest first, optionally for one clinic.
    static func pendingLateRequests(clinic: UUID? = nil) async throws -> [LateRequest] {
        var q = supabase.from("late_requests").select().eq("status", value: "pending")
        if let clinic { q = q.eq("clinic_id", value: clinic) }
        return try await q.order("created_at", ascending: true).execute().value
    }

    /// Tara answers a late request. Approving places the player; a full
    /// clinic is refused (clinic_full, "8/8" as the hint) until she says yes
    /// (decision 0072). The yes is sent only when she gave one.
    static func resolveLateRequest(id: UUID, approve: Bool, evenIfFull: Bool = false) async throws {
        struct P: Encodable { let p_request: UUID; let p_approve: Bool; let p_even_if_full: Bool? }
        _ = try await supabase
            .rpc("resolve_late_request", params: P(p_request: id, p_approve: approve, p_even_if_full: evenIfFull ? true : nil))
            .execute()
    }

    /// Unread admin notices. RLS scopes rows to the signed-in account, so a
    /// non-admin simply sees their own (player) notifications here.
    static func unreadNotices() async throws -> [AdminNotice] {
        try await supabase
            .from("notifications")
            .select("id,type,body,created_at")
            .is("read_at", value: nil)
            .in("type", values: ["player_canceled", "invitation_declined", "invitation_accepted"])
            .order("created_at", ascending: false)
            .limit(30)
            .execute()
            .value
    }
}

/// A row from `search_players`. Flatter than `PlayerProfile`: the RPC returns a
/// table shaped for the directory, including a derived `age` for juniors and a
/// `has_notes` flag so Tara can see who she has written about without exposing
/// the note itself.
struct PlayerSearchResult: Codable, Identifiable, Sendable {
    let id: UUID
    let firstName: String
    let lastName: String
    let kind: String
    let age: Int?
    let adultRating: Double?
    let isMember: Bool
    let isActive: Bool
    let hasNotes: Bool
    /// The note the player wrote at level entry, only Tara reads it (0012/0013).
    let levelNote: String?
    /// Signed the current waiver (decision 0013 §4).
    let waiverAccepted: Bool?
    /// "female", "male" or nil (decision 0044); picks "Ladies" or "Men's"
    /// in a level label (decision 0048).
    var gender: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, kind, age, gender
        case firstName = "first_name"
        case lastName = "last_name"
        case adultRating = "adult_rating"
        case isMember = "is_member"
        case isActive = "is_active"
        case hasNotes = "has_notes"
        case levelNote = "level_note"
        case waiverAccepted = "waiver_accepted"
    }

    var displayName: String { "\(firstName) \(lastName)" }

    /// "Junior, 9", so a child is not taken for an adult; nil for an adult.
    var juniorLine: String? {
        guard kind == "junior" else { return nil }
        return age.map { "Junior, \($0)" } ?? "Junior"
    }
}

enum PersonName {
    /// "Maria Alvarez" from two columns that may be empty; nil when both are.
    static func full(_ first: String?, _ last: String?) -> String? {
        let name = [first, last].compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return name.isEmpty ? nil : name
    }
}

// MARK: - Money (20260927100003)

/// One person who owes a fee now, from admin_fees_due (20261002000001).
struct FeeDue: Decodable, Sendable {
    let registrationId: UUID
    let kind: String
    let amountCents: Int
    /// "not_charged", or "declined" when an earlier try failed.
    let state: String
    let hasCard: Bool

    enum CodingKeys: String, CodingKey {
        case kind, state
        case registrationId = "registration_id"
        case amountCents = "amount_cents"
        case hasCard = "has_card"
    }
}

/// stripe-charge's answer: Stripe's status for every pending row it took.
struct StripeChargeAnswer: Decodable, Sendable {
    let processed: [String: String]?
}

/// One clinic's money, from admin_money_clinics. Admin only.
struct MoneyClinic: Decodable, Identifiable, Sendable {
    let clinicId: UUID
    let clinicName: String
    let startsAt: Date
    let canceled: Bool
    /// Not charged yet AND the player has a card. Action Needed shows a
    /// clinic only while this is above 0.
    let chargeableCount: Int

    var id: UUID { clinicId }

    enum CodingKeys: String, CodingKey {
        case canceled
        case clinicId = "clinic_id"
        case clinicName = "clinic_name"
        case startsAt = "starts_at"
        case chargeableCount = "chargeable_count"
    }
}

/// A card whose charge failed and has not gone through since
/// (admin_money_declined). The name is the account holder's, the cardholder.
struct MoneyDecline: Decodable, Identifiable, Sendable {
    let registrationId: UUID
    let clinicId: UUID
    let clinicName: String
    let clinicStartsAt: Date
    let firstName: String?
    let lastName: String?
    let amountCents: Int?
    let failureCode: String?
    /// The account has since been deleted (20260927300001): nobody can fix
    /// that card, so Action Needed leaves the row out; the web Money tab keeps it.
    let accountDeleted: Bool?
    /// The failed charge the row shows: what Resolved stamps (20260928700001).
    /// Nil from a server without that migration, and then no Resolved.
    let paymentId: UUID?

    var id: UUID { registrationId }
    var displayName: String { PersonName.full(firstName, lastName) ?? "Unknown player" }

    enum CodingKeys: String, CodingKey {
        case registrationId = "registration_id"
        case clinicId = "clinic_id"
        case clinicName = "clinic_name"
        case clinicStartsAt = "clinic_starts_at"
        case firstName = "first_name"
        case lastName = "last_name"
        case amountCents = "amount_cents"
        case failureCode = "failure_code"
        case accountDeleted = "account_deleted"
        case paymentId = "payment_id"
    }
}

/// A charge held for a person (20260927300003): Stripe may or may not have
/// taken it, and only Tara, looking in Stripe, can say which.
struct HeldCharge: Decodable, Identifiable, Sendable {
    let id: UUID
    let amountCents: Int
    let firstName: String?
    let lastName: String?
    let clinicName: String?
    let clinicStartsAt: Date?

    var displayName: String { PersonName.full(firstName, lastName) ?? "Unknown player" }

    enum CodingKeys: String, CodingKey {
        case id
        case amountCents = "amount_cents"
        case firstName = "first_name"
        case lastName = "last_name"
        case clinicName = "clinic_name"
        case clinicStartsAt = "clinic_starts_at"
    }
}

/// A card payment the cardholder's bank is taking back, still open
/// (admin_money_disputes, 20260928200001). Tara answers it in Stripe's
/// dashboard by the respond-by date; a lost one is subtracted from Charged.
struct MoneyDispute: Decodable, Identifiable, Sendable {
    let paymentId: UUID
    let clinicId: UUID
    let clinicName: String
    let clinicStartsAt: Date
    let firstName: String?
    let lastName: String?
    /// What the bank is taking back; can be less than the fee.
    let amountCents: Int
    let reason: String?
    let status: String
    let respondBy: Date?

    var id: UUID { paymentId }
    var displayName: String { PersonName.full(firstName, lastName) ?? "Unknown player" }

    enum CodingKeys: String, CodingKey {
        case reason, status
        case paymentId = "payment_id"
        case clinicId = "clinic_id"
        case clinicName = "clinic_name"
        case clinicStartsAt = "clinic_starts_at"
        case firstName = "first_name"
        case lastName = "last_name"
        case amountCents = "amount_cents"
        case respondBy = "respond_by"
    }
}

/// Stripe's decline codes in words, the same words as the web admin's DECLINE
/// map (Tara, 2026-09-26: "reason codes ... (i.e. NSF, Card Expired, Etc)").
/// A code not listed shows as itself; no code shows nothing.
enum DeclineReason {
    static let labels: [String: String] = [
        "insufficient_funds": "Insufficient funds (NSF)",
        "expired_card": "Card expired",
        "card_declined": "Card declined",
        "generic_decline": "Card declined",
        "do_not_honor": "Card declined by bank",
        "incorrect_cvc": "Wrong security code",
        "incorrect_number": "Wrong card number",
        "lost_card": "Card reported lost",
        "stolen_card": "Card reported stolen",
        "authentication_required": "Needs the cardholder to approve",
        "processing_error": "Processing error, try again",
    ]

    static func label(_ code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        return labels[code] ?? code
    }
}

// MARK: - Level approval, Tara's side (decision 0048)

/// One row of `admin_level_approvals()`: a request waiting for Tara, or an
/// approval she has given.
struct AdminLevelApproval: Decodable, Identifiable, Hashable, Sendable {
    let playerId: UUID
    let firstName: String
    let lastName: String
    let adultRating: Double?
    let level: Double
    let status: String
    let label: String

    var id: String { "\(playerId.uuidString)-\(level)" }
    var isRequest: Bool { status == "requested" }
    var name: String { "\(firstName) \(lastName)" }

    enum CodingKeys: String, CodingKey {
        case level, status, label
        case playerId = "player_id"
        case firstName = "first_name"
        case lastName = "last_name"
        case adultRating = "adult_rating"
    }
}

extension AdminRepository {
    static func levelApprovals() async throws -> [AdminLevelApproval] {
        try await supabase.rpc("admin_level_approvals").execute().value
    }

    /// true approves (a request, or straight from the profile); false
    /// declines a request or removes an approval.
    static func setLevelApproval(playerId: UUID, level: Double, approved: Bool) async throws {
        struct P: Encodable { let p_player: UUID; let p_level: Double; let p_approved: Bool }
        try await supabase
            .rpc("admin_set_level_approval", params: P(p_player: playerId, p_level: level, p_approved: approved))
            .execute()
    }
}

/// A parent asking Tara to approve a child for a program that needs it
/// (decision 0061), as `admin_program_approvals` returns it. Her phone shows
/// the waiting ones in Action Needed (decision 0065; her laptop's Juniors tab
/// has had them since 2026-11-18).
struct AdminProgramApproval: Decodable, Identifiable, Hashable, Sendable {
    let playerId: UUID
    let childFirstName: String
    let childLastName: String
    let age: Int?
    let parentFirstName: String?
    let parentLastName: String?
    let programId: UUID
    let programName: String
    let status: String
    /// The parent's note with the request (decision 0066); nil before
    /// 20261207000002 or when none was written.
    var requestNote: String? = nil

    var id: String { "\(playerId.uuidString)-\(programId.uuidString)" }
    var isRequest: Bool { status == "requested" }
    var childName: String { "\(childFirstName) \(childLastName)" }
    var parentName: String? { PersonName.full(parentFirstName, parentLastName) }

    enum CodingKeys: String, CodingKey {
        case age, status
        case playerId = "player_id"
        case childFirstName = "child_first_name"
        case childLastName = "child_last_name"
        case parentFirstName = "parent_first_name"
        case parentLastName = "parent_last_name"
        case programId = "program_id"
        case programName = "program_name"
        case requestNote = "request_note"
    }
}

extension AdminRepository {
    static func programApprovals() async throws -> [AdminProgramApproval] {
        try await supabase.rpc("admin_program_approvals").execute().value
    }

    /// Approve or Decline a waiting request. Refuses approval_already_decided
    /// when it was answered meanwhile (on her laptop, say).
    static func decideProgramApproval(child: UUID, program: UUID, approve: Bool) async throws {
        struct P: Encodable { let p_child: UUID; let p_program: UUID; let p_approve: Bool }
        try await supabase
            .rpc("admin_decide_program_approval", params: P(p_child: child, p_program: program, p_approve: approve))
            .execute()
    }
}

/// A parent asking Tara to let a child drop in to one class of a session
/// (decision 0063), as `admin_junior_dropins` returns it. Her laptop's
/// Action Needed has had these since 2026-12-03; her phone shows the waiting
/// ones there too, with the same Approve and Decline.
struct AdminDropinRequest: Decodable, Identifiable, Hashable, Sendable {
    let dropinId: UUID
    let programName: String
    /// The class date, "2027-01-11", New York's calendar.
    let classDate: String
    /// When the class starts, as the server sends it.
    let startsAt: String?
    let childFirstName: String
    let childLastName: String
    let age: Int?
    let parentFirstName: String?
    let parentLastName: String?
    /// var: her answer shows on the row before the reload (AdminJuniorSessionModel).
    var status: String
    // For the session's page (AdminJuniorsView); Action Needed does not draw them.
    var parentPhone: String? = nil
    var wasMember: Bool? = nil
    var noShow: Bool? = nil
    var feeState: String? = nil
    var failureCode: String? = nil
    var paymentId: UUID? = nil
    /// What the pro wrote when they added the child courtside.
    var walkinNote: String? = nil

    var id: UUID { dropinId }
    var isRequest: Bool { status == "requested" }
    /// A request waits for her until the class starts (spec 02: "Requests
    /// remain open until the class starts"); after that it is not hers to
    /// answer on the phone.
    func isOpen(now: Date) -> Bool {
        guard isRequest else { return false }
        guard let start = JuniorClock.moment(startsAt) else { return true }
        return start > now
    }
    /// "Quinn Brown (5) asked to drop in to Red Dot on Mon, Jan 11, 4:00 PM",
    /// her laptop's words and time, with the age as the program requests show it.
    var line: String {
        "\(childFirstName) \(childLastName)\(age.map { " (\($0))" } ?? "") asked to drop in to \(programName) on \(when)"
    }
    private var when: String { Self.when(startsAt, classDate) }

    /// "Mon, Jan 11, 4:00 PM", New York's clock; the day alone without a time.
    static func when(_ startsAt: String?, _ classDate: String) -> String {
        guard let start = JuniorClock.moment(startsAt) else { return JuniorSessionWords.classDay(classDate) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = ServiceWeek.timeZone
        f.dateFormat = "EEE, MMM d, h:mm a"
        return f.string(from: start)
    }
    var parentName: String? { PersonName.full(parentFirstName, parentLastName) }

    enum CodingKeys: String, CodingKey {
        case age, status
        case dropinId = "dropin_id"
        case programName = "program_name"
        case classDate = "class_date"
        case startsAt = "starts_at"
        case childFirstName = "child_first_name"
        case childLastName = "child_last_name"
        case parentFirstName = "parent_first_name"
        case parentLastName = "parent_last_name"
        case parentPhone = "parent_phone"
        case wasMember = "was_member"
        case noShow = "no_show"
        case feeState = "fee_state"
        case failureCode = "failure_code"
        case paymentId = "payment_id"
        case walkinNote = "walkin_note"
    }
}

extension AdminRepository {
    static func dropinRequests() async throws -> [AdminDropinRequest] {
        try await supabase.rpc("admin_junior_dropins").execute().value
    }

    /// Approve or Decline a waiting drop-in. Refuses dropin_not_open when it
    /// was answered or canceled meanwhile.
    static func decideDropin(_ dropin: UUID, approve: Bool) async throws {
        struct P: Encodable { let p_dropin: UUID; let p_approve: Bool }
        try await supabase
            .rpc("admin_decide_dropin", params: P(p_dropin: dropin, p_approve: approve))
            .execute()
    }
}

/// A child whose parent signed them up for a session of a program that needs
/// Tara (decision 0073), as `admin_junior_signup_requests` returns it: not
/// in, not counted and not charged until she says yes.
struct AdminSignupRequest: Decodable, Identifiable, Hashable, Sendable {
    let signupId: UUID
    let sessionId: UUID
    let programName: String
    let weekday: Int
    let startTime: String
    let firstDate: String
    let childFirstName: String
    let childLastName: String
    let age: Int?
    let parentFirstName: String?
    let parentLastName: String?
    let status: String
    var signedUp: Int
    let capacity: Int

    var id: UUID { signupId }
    var isRequest: Bool { status == "requested" }
    var isFull: Bool { signedUp >= capacity }
    var childName: String { "\(childFirstName) \(childLastName)" }
    /// "Ava Cole (9) signed up for Junior Elite", her laptop's words, with the
    /// age as the program requests show it.
    var line: String { "\(childName)\(age.map { " (\($0))" } ?? "") signed up for \(programName)" }
    /// "Mondays at 5:00 PM, starting Jan 4. 6 of 8 signed up."
    var sessionLine: String {
        "\(JuniorSessionWords.weekdayPlural(weekday)) at \(JuniorSessionWords.wallTime(startTime)), "
            + "starting \(JuniorSessionWords.monthDay(firstDate)). \(signedUp) of \(capacity) signed up."
    }
    var parentName: String? { PersonName.full(parentFirstName, parentLastName) }
    /// Her laptop's question before a yes past the maximum.
    var fullQuestion: String { "Are you sure you want to approve \(childName)? This session is full (\(signedUp)/\(capacity))." }

    enum CodingKeys: String, CodingKey {
        case weekday, age, status, capacity
        case signupId = "signup_id"
        case sessionId = "session_id"
        case programName = "program_name"
        case startTime = "start_time"
        case firstDate = "first_date"
        case childFirstName = "child_first_name"
        case childLastName = "child_last_name"
        case parentFirstName = "parent_first_name"
        case parentLastName = "parent_last_name"
        case signedUp = "signed_up"
    }
}

extension AdminRepository {
    static func signupRequests() async throws -> [AdminSignupRequest] {
        try await supabase.rpc("admin_junior_signup_requests").execute().value
    }

    /// Her yes or no on a waiting sign-up. Refuses signup_not_open when it was
    /// answered or canceled meanwhile, and session_over after the last class.
    static func decideSignup(_ signup: UUID, approve: Bool) async throws {
        struct P: Encodable { let p_signup: UUID; let p_approve: Bool }
        try await supabase
            .rpc("admin_decide_signup", params: P(p_signup: signup, p_approve: approve))
            .execute()
    }
}

/// A child a pro added to a class courtside who is not in the app yet
/// (admin_junior_walkins, 20261210000005): nobody has been billed. Read only
/// on the phone; she links the child to a family on her laptop.
struct AdminWalkin: Decodable, Identifiable, Sendable {
    let id: UUID
    let programName: String
    let classDate: String
    let startsAt: String?
    let childFirstName: String
    let childLastName: String
    let parentName: String?
    let parentPhone: String?
    let note: String?

    /// Her laptop's words.
    var line: String {
        "\(childFirstName) \(childLastName) walked in to \(programName) on \(AdminDropinRequest.when(startsAt, classDate))"
    }
    var parentLine: String? {
        let who = [parentName, parentPhone].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        return who.isEmpty ? nil : "Parent: \(who)"
    }

    enum CodingKeys: String, CodingKey {
        case note
        case id = "walkin_id"
        case programName = "program_name"
        case classDate = "class_date"
        case startsAt = "starts_at"
        case childFirstName = "child_first_name"
        case childLastName = "child_last_name"
        case parentName = "parent_name"
        case parentPhone = "parent_phone"
    }
}

extension AdminRepository {
    static func walkins() async throws -> [AdminWalkin] {
        try await supabase.rpc("admin_junior_walkins").execute().value
    }
}
