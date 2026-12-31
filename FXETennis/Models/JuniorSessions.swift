//
//  JuniorSessions.swift
//  FXETennis
//
//  Juniors phase 2 for parents (decision 0063, spec 02): a child's
//  school-year sessions, Register for Session, Request Drop-In, Can't Attend
//  and the family's bookings. The members' site built it first
//  (web/play/play.js, "juniors sessions"); this is the same behaviour and the
//  same words, so a parent reads one thing on either.
//
//  Reads: junior_sessions_for_child (this child's price and opening, never a
//  cap or a count: hard rule 1) and my_junior_bookings. The server decides
//  every write; these types only carry its answers, pick the one thing a
//  session offers, and turn its refusals into one line each.
//
//  Dates and times. A class date (Postgres `date`) and a class time (`time`,
//  no zone) are Charlotte's wall clock as stored, so they are written as they
//  are: a date-only value is never turned into a moment and back, which moves
//  it a day in some zones. Only "has this class started" needs a moment, and
//  it is taken on America/New_York's calendar (ClubTime), whatever the phone's
//  zone. An opening (`timestamptz`) is a moment, written in New York.
//

import Foundation
import Supabase

/// One session open to one child, as `junior_sessions_for_child` returns it.
/// No cap, no count, no other child: the function has none to give.
struct JuniorSession: Decodable, Identifiable, Hashable, Sendable {
    let sessionId: UUID
    let programName: String
    let title: String
    /// 0 = Sunday, as Postgres DOW.
    let weekday: Int
    let firstDate: String
    let lastDate: String
    let startTime: String
    let endTime: String
    /// Every class still in the session, days off already left out.
    let classDates: [String]
    let daysOff: [String]
    /// This child's prices: the server picks member or non-member by the
    /// family (family_is_member). Nil only if a row ever came without one,
    /// and then no price is shown rather than a made-up one.
    let priceCents: Int?
    let dropinPriceCents: Int?
    /// False: drop-in only (Tara's switch).
    let signupOpen: Bool
    /// This family's opening: member or public, the server picks.
    let signupOpensAt: Date?
    let needsApproval: Bool
    /// "approved" when this family may register, "declined" when Tara said no
    /// to this session's sign-up (decision 0073).
    let approvalStatus: String?
    let mySignupId: UUID?
    /// requested (waiting for Tara), in, or declined; nil without a sign-up.
    let mySignupStatus: String?
    /// The session's program, so its card can open Request Approval (issue 203).
    let programId: UUID?
    /// Drop-ins open a week at a time here and none of the coming dates is
    /// open to this family yet (decision 0072). False from an older server.
    let dropinsOpenLater: Bool

    var id: UUID { sessionId }
    var isSignedUp: Bool { mySignupStatus == "in" }

    enum CodingKeys: String, CodingKey {
        case title, weekday
        case sessionId = "session_id"
        case programName = "program_name"
        case firstDate = "first_date"
        case lastDate = "last_date"
        case startTime = "start_time"
        case endTime = "end_time"
        case classDates = "class_dates"
        case daysOff = "days_off"
        case priceCents = "price_cents"
        case dropinPriceCents = "dropin_price_cents"
        case signupOpen = "signup_open"
        case signupOpensAt = "signup_opens_at"
        case needsApproval = "needs_approval"
        case approvalStatus = "approval_status"
        case mySignupId = "my_signup_id"
        case mySignupStatus = "my_signup_status"
        case programId = "program_id"
        case dropinsOpenLater = "dropins_open_later"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dropinsOpenLater = try c.decodeIfPresent(Bool.self, forKey: .dropinsOpenLater) ?? false
        sessionId = try c.decode(UUID.self, forKey: .sessionId)
        programId = try c.decodeIfPresent(UUID.self, forKey: .programId)
        programName = try c.decodeIfPresent(String.self, forKey: .programName) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        weekday = try c.decodeIfPresent(Int.self, forKey: .weekday) ?? -1
        firstDate = try c.decodeIfPresent(String.self, forKey: .firstDate) ?? ""
        lastDate = try c.decodeIfPresent(String.self, forKey: .lastDate) ?? ""
        startTime = try c.decodeIfPresent(String.self, forKey: .startTime) ?? ""
        endTime = try c.decodeIfPresent(String.self, forKey: .endTime) ?? ""
        classDates = try c.decodeIfPresent([String].self, forKey: .classDates) ?? []
        daysOff = try c.decodeIfPresent([String].self, forKey: .daysOff) ?? []
        priceCents = try c.decodeIfPresent(Int.self, forKey: .priceCents)
        dropinPriceCents = try c.decodeIfPresent(Int.self, forKey: .dropinPriceCents)
        signupOpen = try c.decodeIfPresent(Bool.self, forKey: .signupOpen) ?? false
        // Read as text and parsed here, so the row decodes the same under the
        // Supabase client's decoder and a plain one.
        signupOpensAt = JuniorClock.moment(try c.decodeIfPresent(String.self, forKey: .signupOpensAt))
        needsApproval = try c.decodeIfPresent(Bool.self, forKey: .needsApproval) ?? false
        approvalStatus = try c.decodeIfPresent(String.self, forKey: .approvalStatus)
        mySignupId = try c.decodeIfPresent(UUID.self, forKey: .mySignupId)
        mySignupStatus = try c.decodeIfPresent(String.self, forKey: .mySignupStatus)
    }
}

/// A drop-in's state, always shown with its word (never colour alone).
enum JuniorDropinStatus: String, Hashable, Sendable {
    case requested, approved, declined, canceled

    var label: String {
        switch self {
        case .requested: return "Requested"
        case .approved: return "Approved"
        case .declined: return "Declined"
        case .canceled: return "Canceled"
        }
    }

    /// The status colours and shape the chip borrows: Requested waits like
    /// the Waitlist, Approved is in, the other two are red.
    var look: Brand.Status {
        switch self {
        case .requested: return .playerPool
        case .approved: return .youreIn
        case .declined, .canceled: return .canceled
        }
    }

    /// Asked for or approved: the date is still live.
    var isLive: Bool { self == .requested || self == .approved }
}

/// One row of `my_junior_bookings()`: a child's sign-up or one drop-in date,
/// for this account's own children only.
struct JuniorBooking: Decodable, Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable { case session, dropin, other }

    let kind: Kind
    let id: UUID
    let childId: UUID
    let childFirstName: String
    let sessionId: UUID
    let programName: String
    let weekday: Int
    /// A drop-in's date; nil for a sign-up.
    let classDate: String?
    let startTime: String
    /// A sign-up: requested / in / declined / canceled. A drop-in: JuniorDropinStatus.
    let status: String
    /// A sign-up's Can't Attend dates.
    let cantAttend: [String]
    /// The session's first and last class; nil from a server before
    /// 20261228000012.
    let firstDate: String?
    let lastDate: String?

    /// A sign-up Tara has not answered (decision 0073).
    var isWaitingSignup: Bool { kind == .session && status == "requested" }
    var dropinStatus: JuniorDropinStatus? { kind == .dropin ? JuniorDropinStatus(rawValue: status) : nil }

    enum CodingKeys: String, CodingKey {
        case kind, id, weekday, status
        case childId = "child_id"
        case childFirstName = "child_first_name"
        case sessionId = "session_id"
        case programName = "program_name"
        case classDate = "class_date"
        case startTime = "start_time"
        case cantAttend = "cant_attend"
        case firstDate = "first_date"
        case lastDate = "last_date"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decodeIfPresent(String.self, forKey: .kind) {
        case "session": kind = .session
        case "dropin": kind = .dropin
        default: kind = .other
        }
        id = try c.decode(UUID.self, forKey: .id)
        childId = try c.decode(UUID.self, forKey: .childId)
        childFirstName = try c.decodeIfPresent(String.self, forKey: .childFirstName) ?? ""
        sessionId = try c.decode(UUID.self, forKey: .sessionId)
        programName = try c.decodeIfPresent(String.self, forKey: .programName) ?? ""
        weekday = try c.decodeIfPresent(Int.self, forKey: .weekday) ?? -1
        classDate = try c.decodeIfPresent(String.self, forKey: .classDate)
        startTime = try c.decodeIfPresent(String.self, forKey: .startTime) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
        cantAttend = try c.decodeIfPresent([String].self, forKey: .cantAttend) ?? []
        firstDate = try c.decodeIfPresent(String.self, forKey: .firstDate)
        lastDate = try c.decodeIfPresent(String.self, forKey: .lastDate)
    }
}

/// Charlotte's clock for class dates and times.
enum JuniorClock {
    static let zone = ServiceWeek.timeZone

    /// "yyyy-MM-dd" as numbers, or nil.
    static func ymd(_ s: String) -> (year: Int, month: Int, day: Int)? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return (p[0], p[1], p[2])
    }

    /// "HH:mm" or "HH:mm:ss" as numbers, or nil.
    static func hms(_ s: String) -> (hour: Int, minute: Int, second: Int)? {
        let p = s.split(separator: ":").map { Int(Double($0) ?? -1) }
        guard p.count >= 2, p.allSatisfy({ $0 >= 0 }) else { return nil }
        return (p[0], p[1], p.count > 2 ? p[2] : 0)
    }

    /// The moment a class on `date` at `time` starts, in New York.
    static func start(date: String, time: String) -> Date? {
        guard let d = ymd(date), let t = hms(time) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return cal.date(from: DateComponents(year: d.year, month: d.month, day: d.day,
                                             hour: t.hour, minute: t.minute, second: t.second))
    }

    /// Has this class started, on New York's clock? Display only: the server
    /// refuses a late Can't Attend, drop-in or cancel itself (class_started).
    /// Unreadable values count as not started, so the server decides.
    static func hasStarted(date: String, time: String, now: Date) -> Bool {
        guard let s = start(date: date, time: time) else { return false }
        return s <= now
    }

    /// A Postgres timestamptz as text, with or without fractional seconds.
    static func moment(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

/// One drop-in date on a session card.
struct JuniorDropinRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let date: String
    let status: JuniorDropinStatus
    /// Requested or Approved, before the class starts.
    let canCancel: Bool
}

/// The one thing a session card offers, in the members' site's order.
enum JuniorSessionAction: Equatable, Sendable {
    /// Signed up: You're In! and Can't Attend.
    case youreIn
    /// Signed up, and Tara has not answered (decision 0073): her line, and
    /// Cancel for that sign-up.
    case waiting(UUID)
    /// Tara said no to this sign-up.
    case declined
    /// Tara switched sign-up off.
    case dropinOnly
    /// Before this family's opening.
    case opens(Date)
    /// The last class has started.
    case closed
    /// The program needs Tara's yes and this child does not have it.
    case askApproval
    case register
}

enum JuniorSessionPlan {
    static func action(_ s: JuniorSession, now: Date) -> JuniorSessionAction {
        if s.isSignedUp { return .youreIn }
        if s.mySignupStatus == "requested", let id = s.mySignupId { return .waiting(id) }
        if s.mySignupStatus == "declined" { return .declined }
        // A sign-up in a state this version does not know: never a second Register.
        if let status = s.mySignupStatus, status != "canceled" { return .closed }
        if !s.signupOpen { return .dropinOnly }
        if let opens = s.signupOpensAt, now < opens { return .opens(opens) }
        if JuniorClock.hasStarted(date: s.lastDate, time: s.startTime, now: now) { return .closed }
        if s.needsApproval && s.approvalStatus != "approved" { return .askApproval }
        return .register
    }

    /// The drop-in days wait behind their button while the whole session can
    /// be registered for (Tara, 2026-12-28: the days were pressed by mistake).
    static func hidesDropinDays(_ s: JuniorSession, now: Date) -> Bool { action(s, now: now) == .register }

    /// When the card changes on its own: the opening, and each class's start
    /// (a date leaves the drop-ins, the last one closes the session).
    static func moments(_ s: JuniorSession, after now: Date = .now) -> [Date] {
        ([s.signupOpensAt] + (s.classDates + [s.lastDate]).map { JuniorClock.start(date: $0, time: s.startTime) })
            .compactMap { $0 }.filter { $0 > now }.sorted()
    }

    /// This child's rows for this session.
    static func mine(_ s: JuniorSession, child: UUID, bookings: [JuniorBooking]) -> [JuniorBooking] {
        bookings.filter { $0.childId == child && $0.sessionId == s.sessionId }
    }

    /// One drop-in per date: a live one (asked for or approved) if there is
    /// one, else Declined, else Canceled; by date. A date canceled and asked
    /// for again has two rows; the live one is the one that matters.
    static func dropinsByDate(_ rows: [JuniorBooking]) -> [JuniorBooking] {
        func rank(_ r: JuniorBooking) -> Int {
            switch r.dropinStatus {
            case .requested?, .approved?: return 0
            case .declined?: return 1
            default: return 2
            }
        }
        var best: [String: JuniorBooking] = [:]
        for r in rows where r.kind == .dropin {
            guard let date = r.classDate else { continue }
            if let had = best[date], rank(had) <= rank(r) { continue }
            best[date] = r
        }
        return best.values.sorted { ($0.classDate ?? "") < ($1.classDate ?? "") }
    }

    /// The drop-in dates a parent can pick: class dates not yet started, not
    /// a day off, and not already asked for or decided. Nothing for a child
    /// signed up for the whole session (decision 0063 §3).
    static func dropinDatesOffered(_ s: JuniorSession, child: UUID, bookings: [JuniorBooking], now: Date) -> [String] {
        guard !s.isSignedUp else { return [] }
        let taken = Set(dropinsByDate(mine(s, child: child, bookings: bookings))
            .filter { $0.dropinStatus != .canceled }
            .compactMap(\.classDate))
        let off = Set(s.daysOff)
        return s.classDates.filter {
            !off.contains($0) && !taken.contains($0)
                && !JuniorClock.hasStarted(date: $0, time: s.startTime, now: now)
        }
    }

    /// The asked dates under a session card, each with its chip.
    static func dropinRows(_ s: JuniorSession, child: UUID, bookings: [JuniorBooking], now: Date) -> [JuniorDropinRow] {
        guard !s.isSignedUp else { return [] }
        return dropinsByDate(mine(s, child: child, bookings: bookings)).compactMap { r in
            guard let date = r.classDate, let status = r.dropinStatus else { return nil }
            return JuniorDropinRow(id: r.id, date: date, status: status,
                                   canCancel: status.isLive && !JuniorClock.hasStarted(date: date, time: s.startTime, now: now))
        }
    }

    /// "Tara will confirm each date." under a session card (decision 0070):
    /// the program needs her approval, or one of the child's dates shown
    /// there still waits for her.
    static func showsDropinConfirmLine(_ s: JuniorSession, rows: [JuniorDropinRow]) -> Bool {
        JuniorSessionCopy.showsDropinConfirmLine(needsApproval: s.needsApproval,
                                                 waiting: rows.contains { $0.status == .requested })
    }

    /// The dates Text Tara asks about: still requested, and the class not
    /// started (spec 02: a request is open until then; Tara's queue hides it
    /// after).
    static func textTaraDates(_ rows: [JuniorDropinRow], startTime: String, now: Date) -> [String] {
        rows.filter { $0.status == .requested && !JuniorClock.hasStarted(date: $0.date, time: startTime, now: now) }
            .map(\.date)
    }

    /// The live sign-up's row: the one my_signup_id names.
    static func signup(_ s: JuniorSession, bookings: [JuniorBooking]) -> JuniorBooking? {
        guard let id = s.mySignupId else { return nil }
        return bookings.first { $0.kind == .session && $0.id == id }
    }

    /// The dates already reported as Can't Attend.
    static func cantAttendReported(_ s: JuniorSession, bookings: [JuniorBooking]) -> [String] {
        signup(s, bookings: bookings)?.cantAttend ?? []
    }

    /// The dates a signed-up child can still be reported away for.
    static func cantAttendDatesOffered(_ s: JuniorSession, bookings: [JuniorBooking], now: Date) -> [String] {
        guard s.isSignedUp else { return [] }
        let reported = Set(cantAttendReported(s, bookings: bookings))
        return s.classDates.filter {
            !reported.contains($0) && !JuniorClock.hasStarted(date: $0, time: s.startTime, now: now)
        }
    }

    /// The family's bookings, on Home and My Children: each child's sessions
    /// and drop-ins still to come, in the server's order. Nothing about anyone else's.
    static func familyBookings(_ rows: [JuniorBooking], now: Date) -> [JuniorBooking] {
        rows.filter { b in
            switch b.kind {
            case .session:
                guard b.status == "in" || b.isWaitingSignup else { return false }
                // The last class has started: it is over, as a drop-in is.
                return b.lastDate.map { !JuniorClock.hasStarted(date: $0, time: b.startTime, now: now) } ?? true
            case .dropin:
                guard b.dropinStatus?.isLive == true, let date = b.classDate else { return false }
                return !JuniorClock.hasStarted(date: date, time: b.startTime, now: now)
            case .other: return false
            }
        }
    }

    // MARK: refusals

    /// Where a refusal sends the parent: the card step, or the child's waiver.
    enum Reopen: Equatable, Sendable { case card, cardDeclined, waiver }

    struct Outcome: Equatable, Sendable {
        /// The line under the session, or nil for none.
        let notice: String?
        let reopens: Reopen?
    }

    /// The sessions functions' refusals in the members' site's words
    /// (sessionOutcome in web/play/play.js), then no signal, then the
    /// juniors screens' own lines.
    static func outcome(for error: Error) -> Outcome {
        let failure = RequestFailure(error)
        if failure == .cancelled { return Outcome(notice: nil, reopens: nil) }
        if failure.isNoAnswer { return Outcome(notice: failure.line, reopens: nil) }
        let m = String(describing: error)
        func say(_ line: String?, _ reopens: Reopen? = nil) -> Outcome { Outcome(notice: line, reopens: reopens) }
        if m.says("card_required") { return say(JuniorSessionCopy.cardRequiredLine, .card) }
        if m.says("card_declined") { return say(CardDecline.line((error as? PostgrestError)?.hint), .cardDeclined) }
        if m.says("junior_waiver_required") { return say(JuniorSessionCopy.waiverRequiredLine, .waiver) }
        if m.says("junior_waiver_not_available") { return say(JuniorSessionCopy.waiverNotAvailableLine) }
        if m.says("session_full") { return say(JuniorSessionCopy.sessionFullLine) }
        if m.says("age_out_of_range") { return say(JuniorSessionCopy.outsideAgesLine) }
        if m.says("program_approval_required") { return say(JuniorSessionCopy.askApprovalLine) }
        if m.says("registration_not_open") { return say(JuniorSessionCopy.notOpenLine) }
        if m.says("dropin_only") { return say(JuniorSessionCopy.dropinOnlyRefusalLine) }
        if m.says("session_over") { return say(JuniorSessionCopy.closedLine) }
        if m.says("session_canceled") { return say(JuniorSessionCopy.sessionCanceledLine) }
        if m.says("class_started") { return say(JuniorSessionCopy.classStartedLine) }
        if m.says("dropin_declined") { return say(JuniorSessionCopy.dropinDeclinedLine) }
        // A double tap, or two phones: the reload shows You're In!.
        if m.says("already_signed_up") { return say(nil) }
        if m.says("session_not_found") || m.says("not_a_class_date")
            || m.says("dropin_not_open") || m.says("dropin_not_open_yet") || m.says("not_signed_up")
            || m.says("signup_not_open") || m.says("signup_declined") {
            return say(JuniorSessionCopy.changedLine)
        }
        return say(JuniorCopy.line(for: error, fallback: JuniorCopy.saveFailedLine))
    }
}

/// The words on a session card, the members' site's, character for character.
enum JuniorSessionWords {
    private static let weekdays = ["Sundays", "Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays"]

    static func weekdayPlural(_ weekday: Int) -> String {
        weekdays.indices.contains(weekday) ? weekdays[weekday] : ""
    }

    /// A date-only value written as stored: a fixed calendar in UTC, so no
    /// phone zone can move it a day.
    private static func dateOnly(_ ymd: String, _ format: String) -> String {
        guard let d = JuniorClock.ymd(ymd) else { return ymd }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let date = cal.date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: 12)) else { return ymd }
        return formatter(format, zone: cal.timeZone).string(from: date)
    }

    private static func formatter(_ format: String, zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = zone
        f.dateFormat = format
        return f
    }

    /// "Mon, Jan 11".
    static func classDay(_ ymd: String) -> String { dateOnly(ymd, "EEE, MMM d") }
    /// "Jan 11".
    static func monthDay(_ ymd: String) -> String { dateOnly(ymd, "MMM d") }
    /// "Mon Jan 11", as the drop-in notices write it.
    static func shortDay(_ ymd: String) -> String { dateOnly(ymd, "EEE MMM d") }

    /// "4:00 PM", the wall clock as stored.
    static func wallTime(_ hms: String) -> String {
        guard let t = JuniorClock.hms(hms) else { return hms }
        let hour12 = t.hour % 12 == 0 ? 12 : t.hour % 12
        return String(format: "%d:%02d %@", hour12, t.minute, t.hour < 12 ? "AM" : "PM")
    }

    /// "Registration opens Tue, Dec 15, 8:00 AM", in New York.
    static func opensLine(_ moment: Date) -> String {
        "Registration opens " + formatter("EEE, MMM d, h:mm a", zone: JuniorClock.zone).string(from: moment)
    }

    /// "Mondays, Jan 11 to Mar 8".
    static func datesLine(_ s: JuniorSession) -> String {
        "\(weekdayPlural(s.weekday)), \(monthDay(s.firstDate)) to \(monthDay(s.lastDate))"
    }

    /// "4:00 PM – 5:00 PM", the clinic page's form.
    static func timesLine(_ s: JuniorSession) -> String {
        "\(wallTime(s.startTime)) – \(wallTime(s.endTime))"
    }

    /// "Days off: Jan 18, Feb 15", or nil when Tara took none.
    static func daysOffLine(_ s: JuniorSession) -> String? {
        guard !s.daysOff.isEmpty else { return nil }
        return "Days off: " + s.daysOff.map(monthDay).joined(separator: ", ")
    }

    /// "Session: $200, Drop-in: $25": this child's prices as the server sent
    /// them (member or non-member is the server's choice).
    static func pricesLine(_ s: JuniorSession) -> String? {
        guard let session = s.priceCents, let dropin = s.dropinPriceCents else { return nil }
        return "Session: \(session.centsAsPrice), Drop-in: \(dropin.centsAsPrice)"
    }

    /// "Can't Attend: Mon, Jan 25".
    static func cantAttendLine(_ ymd: String) -> String { "Can't Attend: " + classDay(ymd) }

    /// "Register Ava for Red Dot?"
    static func registerQuestion(child: String, program: String) -> String { "Register \(child) for \(program)?" }
    /// "Cancel Ava's sign-up for Junior Elite?" (decision 0073).
    static func cancelSignupQuestion(child: String, program: String) -> String { "Cancel \(child)'s sign-up for \(program)?" }
    /// "Ava's spot in Junior Elite wasn't approved.", the notification's words.
    static func signupDeclinedLine(child: String, program: String) -> String { "\(child)'s spot in \(program) wasn't approved." }
    /// "Cancel the drop-in on Mon, Jan 11?"
    static func cancelDropinQuestion(_ ymd: String) -> String { "Cancel the drop-in on \(classDay(ymd))?" }
    /// "Ava can't attend Mon, Jan 18?"
    static func cantAttendQuestion(child: String, date ymd: String) -> String { "\(child) can't attend \(classDay(ymd))?" }

    /// "Ava, Red Dot".
    static func bookingTitle(_ b: JuniorBooking) -> String { "\(b.childFirstName), \(b.programName)" }

    /// "Mondays at 4:00 PM" for a session, "Mon, Jan 11 at 4:00 PM" for a
    /// drop-in or a session of one day.
    static func bookingWhen(_ b: JuniorBooking) -> String {
        if b.kind == .dropin, let date = b.classDate { return "\(classDay(date)) at \(wallTime(b.startTime))" }
        if let only = b.firstDate, only == b.lastDate { return "\(classDay(only)) at \(wallTime(b.startTime))" }
        return "\(weekdayPlural(b.weekday)) at \(wallTime(b.startTime))"
    }
}

/// The sentences on the sessions screens, the members' site's words. Listed
/// in docs/copy-review.md (hard rule 13); Tara's are marked there.
enum JuniorSessionCopy {
    // Tara's, 2026-12-01 (question 176), and the model's line under it.
    static let dropinSpaceLine = "Drop-ins are only when there is space."
    static let dropinConfirmLine = "\(Club.coach) will confirm each date."
    // Tara's, 2026-12-26 (decision 0072): before a week's drop-ins open.
    static let dropinsOpenLaterLine = "Drop-ins open Thursday at 8 AM for members and Friday at noon for everyone else."

    // Decision 0070 (Tara, 2026-12-13: "The only players that need approval
    // is junior elite and elite. Not red dot."): in a program that does not
    // need her approval a date with space is approved when asked, so the
    // button says Drop In. The confirm line shows where she still confirms:
    // a program that needs approval, or a date of the child's that waits for
    // her there (a full day, or asked before the family's opening). John
    // approved the words 2026-12-13.
    static let requestDropinButton = "Request Drop-In"
    static let dropInButton = "Drop In"
    static func dropinButton(needsApproval: Bool) -> String {
        needsApproval ? requestDropinButton : dropInButton
    }
    static func showsDropinConfirmLine(needsApproval: Bool, waiting: Bool) -> Bool { needsApproval || waiting }

    // Text Tara for Faster Approval (Tara's spec of 2026-11-07, section 02;
    // the button and the text John approved 2026-12-11, B1). It opens the
    // parent's own Messages with the text written; the parent presses Send.
    // It confirms nothing and asks for nothing new.
    static let textTaraButton = "Text \(Club.coach) for Faster Approval"

    /// "Hi Tara, I asked for Quinn to drop in to Red Dot on Mon Jan 11 at
    /// 4:00 PM." Several dates: "Mon Jan 11 and Mon Jan 18", or "Mon Jan 11,
    /// Mon Jan 18 and Mon Jan 25".
    static func textTaraBody(child: String, program: String, dates: [String], startTime: String) -> String {
        let days = dates.sorted().map { JuniorSessionWords.shortDay($0) }
        let joined: String
        switch days.count {
        case 0: joined = ""
        case 1: joined = days[0]
        default: joined = days.dropLast().joined(separator: ", ") + " and " + days[days.count - 1]
        }
        return "Hi \(Club.coach), I asked for \(child) to drop in to \(program) on \(joined) at \(JuniorSessionWords.wallTime(startTime))."
    }

    /// The Messages link: To Tara's number (a US number, +1), the text
    /// written. Nil for a number that is not 10 digits, or 11 starting 1.
    static func textTaraURL(phone: String, body: String) -> URL? {
        let digits = phone.filter(\.isNumber)
        let e164: String
        if digits.count == 10 { e164 = "+1" + digits }
        else if digits.count == 11, digits.first == "1" { e164 = "+" + digits }
        else { return nil }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let text = body.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "sms:\(e164)&body=\(text)")
    }

    /// Tara's, 2026-12-27 (decision 0073).
    static let signupWaitingLine = "\(Club.coach) will confirm your spot in the clinic momentarily."
    static let closedLine = "Registration has closed for this session."
    static let askApprovalLine = "Ask \(Club.coach) for approval first."
    /// Decision 0065: only Tara puts a child outside a program's ages.
    static let outsideAgesLine = "That's outside this program's ages."

    // Refusals.
    static let cardRequiredLine = "Add a card on your Profile to register."
    static let waiverRequiredLine = "Sign the waiver first."
    static let waiverNotAvailableLine = "The waiver isn't available yet."
    static let sessionFullLine = "That session is full now."
    static let notOpenLine = "Registration isn't open yet."
    static let dropinOnlyRefusalLine = "This session is drop-in only."
    static let sessionCanceledLine = "This session has been canceled."
    static let classStartedLine = "That class has already started."
    static let dropinDeclinedLine = "\(Club.coach) declined one of those dates."
    static let changedLine = "That just changed. Here's the latest."
}
