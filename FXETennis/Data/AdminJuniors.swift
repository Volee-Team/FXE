//
//  AdminJuniors.swift
//  FXETennis
//
//  Tara's junior sessions on her phone (2026-12-26: "I don't see juniors on
//  my phone, only pc"): the rows her laptop's Juniors tab reads, which of
//  them the phone shows, and the words on them. The words are the laptop's
//  (web/junior-sessions.js). Read only, but for Approve and Decline on a
//  drop-in; the rest of the setup and the money stay on the laptop.
//
//  Caps and counts are Tara's alone (hard rule 1): every function here calls
//  require_admin(). A count the server did not send is nil, never 0, and the
//  row says it is missing.
//

import Foundation
import Supabase

/// One session, as `admin_junior_sessions` returns it.
struct AdminJuniorSession: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let programId: UUID
    let programName: String
    var title: String? = nil
    /// 0 = Sunday, as Postgres DOW.
    let weekday: Int
    let firstDate: String
    let lastDate: String
    let startTime: String
    let endTime: String
    /// draft, published or canceled.
    let status: String
    /// Every class, days off left out.
    var classDates: [String]? = nil
    var daysOff: [String]? = nil
    var capacity: Int? = nil
    var signedUp: Int? = nil
    var dropinsRequested: Int? = nil

    var isDraft: Bool { status == "draft" }
    var isCanceled: Bool { status == "canceled" }
    /// Her own name for it, else the program's.
    var name: String { title.flatMap { $0.isEmpty ? nil : $0 } ?? programName }

    /// The last class has ended, on New York's clock. A date that cannot be
    /// read counts as not over, so the session stays on the list.
    func isOver(now: Date) -> Bool {
        AdminJuniors.hasEnded(classDates?.max() ?? lastDate, endTime: endTime, now: now)
    }

    enum CodingKeys: String, CodingKey {
        case id, title, weekday, status, capacity
        case programId = "program_id"
        case programName = "program_name"
        case firstDate = "first_date"
        case lastDate = "last_date"
        case startTime = "start_time"
        case endTime = "end_time"
        case classDates = "class_dates"
        case daysOff = "days_off"
        case signedUp = "signed_up"
        case dropinsRequested = "dropins_requested"
    }
}

/// One class of a session, as `admin_junior_session_days` returns it.
struct AdminJuniorDay: Decodable, Identifiable, Hashable, Sendable {
    let classDate: String
    var capacity: Int? = nil
    var signedUp: Int? = nil
    var cantAttend: Int? = nil
    var dropinsApproved: Int? = nil
    var dropinsRequested: Int? = nil

    var id: String { classDate }

    enum CodingKeys: String, CodingKey {
        case capacity
        case classDate = "class_date"
        case signedUp = "signed_up"
        case cantAttend = "cant_attend"
        case dropinsApproved = "dropins_approved"
        case dropinsRequested = "dropins_requested"
    }
}

/// One child's sign-up, as `admin_junior_session_roster` returns it.
struct AdminJuniorSignup: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let childFirstName: String
    let childLastName: String
    var age: Int? = nil
    var parentFirstName: String? = nil
    var parentLastName: String? = nil
    var parentPhone: String? = nil
    /// in or canceled.
    let status: String
    var wasMember: Bool? = nil
    var feeState: String? = nil
    var failureCode: String? = nil
    var cantAttend: [String]? = nil
    var noShows: [String]? = nil

    var isCanceled: Bool { status == "canceled" }

    enum CodingKeys: String, CodingKey {
        case age, status
        case id = "signup_id"
        case childFirstName = "child_first_name"
        case childLastName = "child_last_name"
        case parentFirstName = "parent_first_name"
        case parentLastName = "parent_last_name"
        case parentPhone = "parent_phone"
        case wasMember = "was_member"
        case feeState = "fee_state"
        case failureCode = "failure_code"
        case cantAttend = "cant_attend"
        case noShows = "no_shows"
    }
}

/// One program's sessions on the list.
struct AdminJuniorProgram: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    var sessions: [AdminJuniorSession]
}

/// What the phone shows, and in which order. Pure, for AdminJuniorsTests.
enum AdminJuniors {
    /// Canceled and finished sessions are left to the laptop. Programs stand
    /// where the server first names them, their sessions in its order.
    static func programs(_ sessions: [AdminJuniorSession], now: Date) -> [AdminJuniorProgram] {
        var out: [AdminJuniorProgram] = []
        for s in sessions where !s.isCanceled && !s.isOver(now: now) {
            if let i = out.firstIndex(where: { $0.id == s.programId }) {
                out[i].sessions.append(s)
            } else {
                out.append(AdminJuniorProgram(id: s.programId, name: s.programName, sessions: [s]))
            }
        }
        return out
    }

    static func hasEnded(_ classDate: String, endTime: String, now: Date) -> Bool {
        JuniorClock.start(date: classDate, time: endTime).map { $0 <= now } ?? false
    }

    /// The classes not over yet: one going on now is still here.
    static func classesAhead(_ days: [AdminJuniorDay], endTime: String, now: Date) -> [AdminJuniorDay] {
        days.filter { !hasEnded($0.classDate, endTime: endTime, now: now) }
    }

    /// Drop-ins for the classes ahead first, then the past ones; the server's
    /// order inside each.
    static func dropinsInOrder(_ rows: [AdminDropinRequest], endTime: String, now: Date) -> [AdminDropinRequest] {
        let over = { (r: AdminDropinRequest) in hasEnded(r.classDate, endTime: endTime, now: now) }
        return rows.filter { !over($0) } + rows.filter(over)
    }

    // MARK: the words

    /// "Mondays, 4:00 PM to 5:00 PM".
    static func whenLine(_ s: AdminJuniorSession) -> String {
        "\(JuniorSessionWords.weekdayPlural(s.weekday)), \(JuniorSessionWords.wallTime(s.startTime)) to \(JuniorSessionWords.wallTime(s.endTime))"
    }

    /// "Jan 11 to Mar 8".
    static func datesLine(_ s: AdminJuniorSession) -> String {
        "\(JuniorSessionWords.monthDay(s.firstDate)) to \(JuniorSessionWords.monthDay(s.lastDate))"
    }

    /// The counts that came, and whether one did not: the screen then says
    /// so (countMissing) instead of leaving it out.
    struct Counts: Equatable, Sendable {
        let line: String
        let missing: Bool
    }

    static let countMissing = "Couldn't load every count."

    /// "6 signed up, 2 drop-ins waiting. Max 8."
    static func counts(_ s: AdminJuniorSession) -> Counts {
        counts([s.signedUp.map { "\($0) signed up" },
                s.dropinsRequested.map { $0 == 1 ? "1 drop-in waiting" : "\($0) drop-ins waiting" }], capacity: s.capacity)
    }

    /// "6 signed up, 1 can't attend, 2 drop-ins, 1 asking. Max 8."
    static func counts(_ d: AdminJuniorDay) -> Counts {
        counts([d.signedUp.map { "\($0) signed up" },
                d.cantAttend.map { "\($0) can't attend" },
                d.dropinsApproved.map { $0 == 1 ? "1 drop-in" : "\($0) drop-ins" },
                d.dropinsRequested.map { "\($0) asking" }], capacity: d.capacity)
    }

    private static func counts(_ parts: [String?], capacity: Int?) -> Counts {
        let known = parts.compactMap { $0 }.joined(separator: ", ")
        let sentences = [known.isEmpty ? nil : "\(known).", capacity.map { "Max \($0)." }].compactMap { $0 }
        return Counts(line: sentences.joined(separator: " "), missing: capacity == nil || parts.contains(nil))
    }

    /// "Can't attend: Jan 18, Jan 25", or nil when there is no such date.
    static func datesList(_ label: String, _ dates: [String]?) -> String? {
        guard let dates, !dates.isEmpty else { return nil }
        return "\(label): " + dates.map(JuniorSessionWords.monthDay).joined(separator: ", ")
    }

    static func dropinStatus(_ status: String) -> String {
        ["requested": "Asking", "approved": "Approved", "declined": "Declined", "canceled": "Canceled"][status] ?? status
    }

    private static let fees = [
        "not_charged": "Not charged yet", "processing": "Processing", "held": "Held, check Stripe", "paid": "Paid",
        "failed": "Declined", "resolved": "Declined, resolved", "refund_pending": "Refund pending", "refunded": "Refunded",
    ]

    /// "Fee: Paid", "Fee: Declined (Card expired)": junior_fee_state in words.
    /// A state this build does not know shows as the server wrote it.
    static func fee(_ state: String?, code: String?) -> String? {
        guard let state else { return nil }
        let line = "Fee: " + (fees[state] ?? state.replacingOccurrences(of: "_", with: " "))
        guard state == "failed", let why = DeclineReason.label(code) else { return line }
        return "\(line) (\(why))"
    }

    /// Nothing is owed by a child who canceled before being charged.
    static func fee(_ s: AdminJuniorSignup) -> String? {
        s.isCanceled && s.feeState == "not_charged" ? nil : fee(s.feeState, code: s.failureCode)
    }

    /// A drop-in has a fee once it is approved, or was charged before it changed.
    static func fee(_ d: AdminDropinRequest) -> String? {
        d.status == "approved" || d.paymentId != nil ? fee(d.feeState, code: d.failureCode) : nil
    }
}

extension AdminRepository {
    private struct SessionParam: Encodable { let p_session: UUID }

    static func juniorSessions() async throws -> [AdminJuniorSession] {
        try await supabase.rpc("admin_junior_sessions").execute().value
    }

    static func juniorDays(session: UUID) async throws -> [AdminJuniorDay] {
        try await supabase.rpc("admin_junior_session_days", params: SessionParam(p_session: session)).execute().value
    }

    static func juniorRoster(session: UUID) async throws -> [AdminJuniorSignup] {
        try await supabase.rpc("admin_junior_session_roster", params: SessionParam(p_session: session)).execute().value
    }

    static func juniorDropins(session: UUID) async throws -> [AdminDropinRequest] {
        try await supabase.rpc("admin_junior_dropins", params: SessionParam(p_session: session)).execute().value
    }
}
