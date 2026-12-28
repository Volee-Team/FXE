//
//  JuniorSessionsTests.swift
//  Juniors phase 2 for parents (decision 0063): the rows of
//  junior_sessions_for_child and my_junior_bookings decoded as
//  20261203000002 returns them, the one thing a session offers, the drop-in
//  dates offered, the Can't Attend dates, the family's bookings, the words,
//  and every refusal's line.
//
//  Expected values are worked out by hand from the rules and the calendar,
//  never read off the code: 2027-01-11 is a Monday (2027-01-01 is a Friday);
//  2026-12-15 is a Tuesday (2026-11-06 was a Friday); 16:00 in Charlotte is
//  21:00 UTC before 2027-03-14 (EST) and 20:00 UTC after it (EDT). The
//  refusal words are the members' site's (PR #172, docs/copy-review.md).
//

import XCTest
import Supabase
@testable import FXETennis

final class JuniorSessionsTests: XCTestCase {
    private let child = UUID(uuidString: "0b5a1f1e-1111-4222-8333-444455556666")!
    private let sibling = UUID(uuidString: "0b5a1f1e-1111-4222-8333-444455556677")!
    private let sessionId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let otherSession = UUID(uuidString: "11111111-1111-4111-8111-111111111122")!
    private let signupId = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!

    private var savedZone: TimeZone!
    private var savedTZ: String?
    override func setUp() {
        super.setUp()
        savedZone = NSTimeZone.default
        savedTZ = ProcessInfo.processInfo.environment["TZ"]
    }
    override func tearDown() {
        if let savedTZ { setenv("TZ", savedTZ, 1) } else { unsetenv("TZ") }
        tzset()
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = savedZone
        super.tearDown()
    }

    /// Puts the whole process in another zone, as a phone set to it would
    /// be: the system zone (TZ, which .formatted() and TimeZone.current
    /// read) and Foundation's default (Calendar.current, DateFormatter).
    private func phone(in zone: String) {
        setenv("TZ", zone, 1)
        tzset()
        NSTimeZone.resetSystemTimeZone()
        NSTimeZone.default = TimeZone(identifier: zone)!
    }

    private func utc(_ iso: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)!
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    // Mondays, 2027-01-11 to 2027-03-08, 4 to 5 PM; days off Jan 18 and
    // Feb 15, so seven classes.
    private let mondayDates = ["2027-01-11", "2027-01-25", "2027-02-01", "2027-02-08",
                               "2027-02-22", "2027-03-01", "2027-03-08"]

    private func sessionJSON(signupOpen: Bool = true,
                             opensAt: String? = "\"2026-12-15T13:00:00+00:00\"",
                             needsApproval: Bool = false,
                             approval: String? = nil,
                             signupStatus: String? = nil,
                             price: Int = 20000, dropin: Int = 2500,
                             classDates: [String]? = nil) -> String {
        let dates = (classDates ?? mondayDates).map { "\"\($0)\"" }.joined(separator: ",")
        return """
        {"session_id":"\(sessionId)","program_id":"22222222-2222-4222-8222-222222222222",
         "program_name":"Red Dot","title":"","weekday":1,"first_date":"2027-01-11","last_date":"2027-03-08",
         "start_time":"16:00:00","end_time":"17:00:00",
         "class_dates":[\(dates)],"days_off":["2027-01-18","2027-02-15"],
         "price_cents":\(price),"dropin_price_cents":\(dropin),"signup_open":\(signupOpen),
         "signup_opens_at":\(opensAt ?? "null"),"dropins_open_at":"2026-12-18T17:00:00+00:00",
         "needs_approval":\(needsApproval),"approval_status":\(approval.map { "\"\($0)\"" } ?? "null"),
         "my_signup_id":\(signupStatus == nil ? "null" : "\"\(signupId)\""),
         "my_signup_status":\(signupStatus.map { "\"\($0)\"" } ?? "null")}
        """
    }

    private func session(_ json: String) throws -> JuniorSession { try decode(JuniorSession.self, json) }

    private func booking(kind: String, id: UUID = UUID(), child: UUID? = nil, session: UUID? = nil,
                         date: String? = nil, status: String, cantAttend: [String]? = nil,
                         first: String = "Ava", days: (String, String)? = nil) -> String {
        """
        {"kind":"\(kind)","id":"\(id)","child_id":"\(child ?? self.child)","child_first_name":"\(first)",
         "session_id":"\(session ?? sessionId)","program_name":"Red Dot","title":"","weekday":1,
         "class_date":\(date.map { "\"\($0)\"" } ?? "null"),"start_time":"16:00:00","end_time":"17:00:00",
         "status":"\(status)","price_cents":2500,"paid":false,
         "cant_attend":\(cantAttend.map { "[" + $0.map { "\"\($0)\"" }.joined(separator: ",") + "]" } ?? "null")\(days.map { ",\"first_date\":\"\($0.0)\",\"last_date\":\"\($0.1)\"" } ?? "")}
        """
    }

    private func bookings(_ rows: [String]) throws -> [JuniorBooking] {
        try decode([JuniorBooking].self, "[" + rows.joined(separator: ",") + "]")
    }

    // MARK: - decoding

    func testSessionRowDecodes() throws {
        let s = try session(sessionJSON())
        XCTAssertEqual(s.id, sessionId)
        XCTAssertEqual(s.programName, "Red Dot")
        XCTAssertEqual(s.weekday, 1)
        XCTAssertEqual(s.firstDate, "2027-01-11")
        XCTAssertEqual(s.lastDate, "2027-03-08")
        XCTAssertEqual(s.startTime, "16:00:00")
        XCTAssertEqual(s.classDates, mondayDates)
        XCTAssertEqual(s.daysOff, ["2027-01-18", "2027-02-15"])
        XCTAssertEqual(s.priceCents, 20000)
        XCTAssertEqual(s.dropinPriceCents, 2500)
        XCTAssertTrue(s.signupOpen)
        XCTAssertEqual(s.signupOpensAt, utc("2026-12-15T13:00:00Z"))
        XCTAssertFalse(s.needsApproval)
        XCTAssertNil(s.approvalStatus)
        XCTAssertNil(s.mySignupId)
        XCTAssertFalse(s.isSignedUp)
    }

    /// Every nullable column null or absent: the row still decodes, nothing
    /// is invented (no price shown rather than "$0").
    func testSessionRowWithNullsAndAbsentFieldsDecodes() throws {
        let s = try session("""
        {"session_id":"\(sessionId)","program_name":"Elite","title":null,"weekday":2,
         "first_date":"2027-01-12","last_date":"2027-01-26","start_time":"17:00:00","end_time":"18:30:00",
         "days_off":null,"price_cents":null,"signup_open":false,"signup_opens_at":null,
         "needs_approval":true,"my_signup_id":null,"my_signup_status":null}
        """)
        XCTAssertEqual(s.title, "")
        XCTAssertEqual(s.classDates, [])
        XCTAssertEqual(s.daysOff, [])
        XCTAssertNil(s.priceCents)
        XCTAssertNil(s.dropinPriceCents)
        XCTAssertNil(s.signupOpensAt)
        XCTAssertNil(s.approvalStatus)
        XCTAssertNil(JuniorSessionWords.pricesLine(s), "no price is shown rather than a made-up one")
        XCTAssertNil(JuniorSessionWords.daysOffLine(s))
    }

    /// Decision 0072: the server says no drop-in date is open yet. A row
    /// from a server without the column says nothing.
    func testDropinsOpenLaterDecodes() throws {
        XCTAssertFalse(try session(sessionJSON()).dropinsOpenLater)
        func row(_ v: String) -> String { sessionJSON(classDates: []).replacingOccurrences(of: "\"weekday\":1", with: "\"weekday\":1,\"dropins_open_later\":\(v)") }
        XCTAssertTrue(try session(row("true")).dropinsOpenLater)
        XCTAssertFalse(try session(row("false")).dropinsOpenLater)
        XCTAssertFalse(try session(row("null")).dropinsOpenLater)
        XCTAssertEqual(JuniorSessionCopy.dropinsOpenLaterLine,
                       "Drop-ins open Thursday at 8 AM for members and Friday at noon for everyone else.")
    }

    func testFractionalSecondsInAnOpeningDecode() throws {
        let s = try session(sessionJSON(opensAt: "\"2026-12-15T13:00:00.000+00:00\""))
        XCTAssertEqual(s.signupOpensAt, utc("2026-12-15T13:00:00Z"))
    }

    func testSignedUpRowDecodes() throws {
        let s = try session(sessionJSON(signupStatus: "in"))
        XCTAssertEqual(s.mySignupId, signupId)
        XCTAssertTrue(s.isSignedUp)
    }

    func testBookingRowsDecode() throws {
        let rows = try bookings([
            booking(kind: "session", id: signupId, status: "in", cantAttend: ["2027-01-25"]),
            booking(kind: "dropin", date: "2027-02-01", status: "requested"),
            booking(kind: "something_new", status: "in"),
        ])
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows[0].kind, .session)
        XCTAssertNil(rows[0].classDate)
        XCTAssertEqual(rows[0].cantAttend, ["2027-01-25"])
        XCTAssertEqual(rows[0].childFirstName, "Ava")
        XCTAssertEqual(rows[1].kind, .dropin)
        XCTAssertEqual(rows[1].classDate, "2027-02-01")
        XCTAssertEqual(rows[1].dropinStatus, .requested)
        XCTAssertEqual(rows[1].cantAttend, [], "a drop-in's null cant_attend is empty")
        XCTAssertEqual(rows[2].kind, .other)
    }

    // MARK: - the one thing a session offers

    func testBeforeTheFamilysOpeningItSaysWhen() throws {
        let s = try session(sessionJSON())
        // 7:59 AM in Charlotte, a minute before 8:00 AM EST.
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2026-12-15T12:59:00Z")), .opens(utc("2026-12-15T13:00:00Z")))
        XCTAssertFalse(JuniorSessionPlan.hidesDropinDays(s, now: utc("2026-12-15T12:59:00Z")), "Nothing to register for yet: the days show")
        XCTAssertEqual(JuniorSessionWords.opensLine(utc("2026-12-15T13:00:00Z")), "Registration opens Tue, Dec 15, 8:00 AM")
    }

    func testAtTheOpeningItIsRegister() throws {
        let s = try session(sessionJSON())
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2026-12-15T13:00:00Z")), .register)
        XCTAssertTrue(JuniorSessionPlan.hidesDropinDays(s, now: utc("2026-12-15T13:00:00Z")), "Register comes first")
    }

    func testNoOpeningMeansRegister() throws {
        let s = try session(sessionJSON(opensAt: nil))
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2026-12-01T00:00:00Z")), .register)
    }

    /// Sign-up off outranks the opening: a drop-in-only session never says
    /// "Registration opens".
    func testSignupOffIsDropinOnlyEvenBeforeTheOpening() throws {
        let s = try session(sessionJSON(signupOpen: false))
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2026-12-15T12:00:00Z")), .dropinOnly)
        XCTAssertFalse(JuniorSessionPlan.hidesDropinDays(s, now: utc("2026-12-15T12:00:00Z")), "Drop-in only: the days are the way in")
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2027-01-20T12:00:00Z")), .dropinOnly)
    }

    func testSignedUpIsYoureInWhateverElseIsTrue() throws {
        let s = try session(sessionJSON(signupOpen: false, needsApproval: true, signupStatus: "in"))
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2027-03-09T12:00:00Z")), .youreIn)
    }

    /// Closed once the last class has started: 2027-03-08 16:00 EST is 21:00 UTC.
    func testClosedOnceTheLastClassStarts() throws {
        let s = try session(sessionJSON())
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2027-03-08T20:59:59Z")), .register)
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2027-03-08T21:00:00Z")), .closed)
    }

    func testApprovalNeededUntilApproved() throws {
        let now = utc("2027-01-01T12:00:00Z")
        for status in [nil, "requested", "declined"] as [String?] {
            let s = try session(sessionJSON(needsApproval: true, approval: status))
            XCTAssertEqual(JuniorSessionPlan.action(s, now: now), .askApproval, status ?? "null")
        }
        let approved = try session(sessionJSON(needsApproval: true, approval: "approved"))
        XCTAssertEqual(JuniorSessionPlan.action(approved, now: now), .register)
    }

    /// Decision 0073: signed up, and Tara has not answered. Her line and
    /// Cancel, never You're In! and never a second Register, whatever else is
    /// true of the session.
    func testASignupTaraHasNotAnsweredWaits() throws {
        let s = try session(sessionJSON(needsApproval: true, approval: "approved", signupStatus: "requested"))
        XCTAssertFalse(s.isSignedUp)
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2027-01-01T12:00:00Z")), .waiting(signupId))
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2027-03-09T12:00:00Z")), .waiting(signupId))
        let shut = try session(sessionJSON(signupOpen: false, needsApproval: true, approval: "approved", signupStatus: "requested"))
        XCTAssertEqual(JuniorSessionPlan.action(shut, now: utc("2026-12-14T12:00:00Z")), .waiting(signupId))
        XCTAssertEqual(JuniorSessionPlan.cantAttendDatesOffered(s, bookings: [], now: utc("2027-01-01T12:00:00Z")), [],
                       "a child who is not in has no class to miss")
    }

    func testASignupInAStateThisVersionDoesNotKnowIsNeverASecondRegister() throws {
        let later = try session(sessionJSON(needsApproval: true, approval: "approved", signupStatus: "on_hold"))
        XCTAssertEqual(JuniorSessionPlan.action(later, now: utc("2027-01-01T12:00:00Z")), .closed)
        let canceled = try session(sessionJSON(needsApproval: true, approval: "approved", signupStatus: "canceled"))
        XCTAssertEqual(JuniorSessionPlan.action(canceled, now: utc("2027-01-01T12:00:00Z")), .register)
    }

    func testASignupTaraSaidNoToSaysSo() throws {
        let s = try session(sessionJSON(needsApproval: true, approval: "declined", signupStatus: "declined"))
        XCTAssertFalse(s.isSignedUp)
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2027-01-01T12:00:00Z")), .declined)
    }

    /// Tara's sentence of 2026-12-27, letter for letter, and the no's words.
    func testTheWordsOfASignupThatWaits() {
        XCTAssertEqual(JuniorSessionCopy.signupWaitingLine, "Tara will confirm your spot in the clinic momentarily.")
        XCTAssertEqual(JuniorSessionWords.signupDeclinedLine(child: "Ava", program: "Junior Elite"),
                       "Ava's spot in Junior Elite wasn't approved.")
        XCTAssertEqual(JuniorSessionWords.cancelSignupQuestion(child: "Ava", program: "Junior Elite"),
                       "Cancel Ava's sign-up for Junior Elite?")
    }

    func testBookingsShowASignupThatWaitsAndNotANo() throws {
        let rows = try bookings([
            booking(kind: "session", status: "requested"),
            booking(kind: "session", status: "declined", first: "Ben"),
            booking(kind: "session", status: "in", first: "Cal"),
            booking(kind: "dropin", date: "2027-02-01", status: "requested", first: "Dee"),
        ])
        let kept = JuniorSessionPlan.familyBookings(rows, now: utc("2027-01-20T12:00:00Z"))
        XCTAssertEqual(kept.map(\.childFirstName), ["Ava", "Cal", "Dee"])
        XCTAssertEqual(kept.map(\.isWaitingSignup), [true, false, false], "only a sign-up waits this way: a drop-in has its own chip")
    }

    /// The site's order: the opening and the close come before approval.
    func testOpeningAndCloseComeBeforeApproval() throws {
        let s = try session(sessionJSON(needsApproval: true))
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2026-12-14T12:00:00Z")), .opens(utc("2026-12-15T13:00:00Z")))
        XCTAssertEqual(JuniorSessionPlan.action(s, now: utc("2027-03-09T12:00:00Z")), .closed)
    }

    // MARK: - a class has started, on Charlotte's clock

    func testClassStartAcrossDaylightSaving() {
        // 2027-01-25 16:00 EST = 21:00 UTC.
        XCTAssertFalse(JuniorClock.hasStarted(date: "2027-01-25", time: "16:00:00", now: utc("2027-01-25T20:59:59Z")))
        XCTAssertTrue(JuniorClock.hasStarted(date: "2027-01-25", time: "16:00:00", now: utc("2027-01-25T21:00:00Z")))
        // 2027-03-15 16:00 EDT = 20:00 UTC (clocks went forward 2027-03-14).
        XCTAssertFalse(JuniorClock.hasStarted(date: "2027-03-15", time: "16:00:00", now: utc("2027-03-15T19:59:59Z")))
        XCTAssertTrue(JuniorClock.hasStarted(date: "2027-03-15", time: "16:00:00", now: utc("2027-03-15T20:00:00Z")))
    }

    // MARK: - drop-in dates offered

    /// Wednesday 2027-01-20: Jan 11 has started. Asked or decided dates are
    /// not offered again; a canceled one is; a sibling's and another
    /// session's rows change nothing.
    func testDropinDatesOffered() throws {
        let s = try session(sessionJSON(signupOpen: false))
        let rows = try bookings([
            booking(kind: "dropin", date: "2027-02-01", status: "requested"),
            booking(kind: "dropin", date: "2027-02-08", status: "declined"),
            booking(kind: "dropin", date: "2027-02-22", status: "canceled"),
            booking(kind: "dropin", date: "2027-03-01", status: "canceled"),
            booking(kind: "dropin", date: "2027-03-01", status: "requested"),
            booking(kind: "dropin", child: sibling, date: "2027-01-25", status: "requested"),
            booking(kind: "dropin", session: otherSession, date: "2027-03-08", status: "approved"),
        ])
        let offered = JuniorSessionPlan.dropinDatesOffered(s, child: child, bookings: rows, now: utc("2027-01-20T12:00:00Z"))
        XCTAssertEqual(offered, ["2027-01-25", "2027-02-22", "2027-03-08"])
    }

    /// On the class's own day it is offered until 4:00 PM, not after.
    func testTodaysClassIsOfferedUntilItStarts() throws {
        let s = try session(sessionJSON())
        XCTAssertEqual(JuniorSessionPlan.dropinDatesOffered(s, child: child, bookings: [], now: utc("2027-01-25T20:59:00Z")).first, "2027-01-25")
        XCTAssertEqual(JuniorSessionPlan.dropinDatesOffered(s, child: child, bookings: [], now: utc("2027-01-25T21:00:00Z")).first, "2027-02-01")
    }

    /// A day off is never offered, even if it were in the list of dates.
    func testADayOffIsNeverOffered() throws {
        let s = try session(sessionJSON(classDates: ["2027-01-11", "2027-01-18", "2027-01-25"]))
        XCTAssertEqual(JuniorSessionPlan.dropinDatesOffered(s, child: child, bookings: [], now: utc("2027-01-01T12:00:00Z")),
                       ["2027-01-11", "2027-01-25"])
    }

    /// A session that opens week by week (decision 0071) sends no dates
    /// before the first week opens: nothing to pick, Register still there.
    func testNoOpenDatesYetOffersNothingAndKeepsRegister() throws {
        let s = try session(sessionJSON(classDates: []))
        let now = utc("2026-12-20T12:00:00Z")
        XCTAssertEqual(JuniorSessionPlan.dropinDatesOffered(s, child: child, bookings: [], now: now), [])
        XCTAssertEqual(JuniorSessionPlan.action(s, now: now), .register)
        XCTAssertEqual(JuniorSessionWords.datesLine(s), "Mondays, Jan 11 to Mar 8")
    }

    /// A child signed up for the whole session does not also drop in.
    func testASignedUpChildIsOfferedNoDropins() throws {
        let s = try session(sessionJSON(signupStatus: "in"))
        let rows = try bookings([booking(kind: "dropin", date: "2027-02-01", status: "requested")])
        XCTAssertEqual(JuniorSessionPlan.dropinDatesOffered(s, child: child, bookings: rows, now: utc("2027-01-20T12:00:00Z")), [])
        XCTAssertEqual(JuniorSessionPlan.dropinRows(s, child: child, bookings: rows, now: utc("2027-01-20T12:00:00Z")), [])
    }

    /// One row per date, live over Declined over Canceled, by date; Cancel
    /// only on Requested or Approved before the class starts.
    func testDropinRows() throws {
        let s = try session(sessionJSON(signupOpen: false))
        let live = UUID(), past = UUID()
        let rows = try bookings([
            booking(kind: "dropin", date: "2027-03-01", status: "canceled"),
            booking(kind: "dropin", id: live, date: "2027-03-01", status: "requested"),
            booking(kind: "dropin", date: "2027-02-08", status: "declined"),
            booking(kind: "dropin", date: "2027-02-22", status: "canceled"),
            booking(kind: "dropin", id: past, date: "2027-01-11", status: "approved"),
            booking(kind: "dropin", child: sibling, date: "2027-01-25", status: "requested"),
        ])
        let got = JuniorSessionPlan.dropinRows(s, child: child, bookings: rows, now: utc("2027-01-20T12:00:00Z"))
        XCTAssertEqual(got.map(\.date), ["2027-01-11", "2027-02-08", "2027-02-22", "2027-03-01"])
        XCTAssertEqual(got.map(\.status), [.approved, .declined, .canceled, .requested])
        XCTAssertEqual(got.map(\.canCancel), [false, false, false, true])
        guard got.count == 4 else { return XCTFail("expected four rows, got \(got.count)") }
        XCTAssertEqual(got[0].id, past)
        XCTAssertEqual(got[3].id, live)
    }

    func testDropinChipWords() {
        XCTAssertEqual(JuniorDropinStatus.requested.label, "Requested")
        XCTAssertEqual(JuniorDropinStatus.approved.label, "Approved")
        XCTAssertEqual(JuniorDropinStatus.declined.label, "Declined")
        XCTAssertEqual(JuniorDropinStatus.canceled.label, "Canceled")
    }

    /// Decision 0070 (Tara, 2026-12-13): only a program that needs her
    /// approval asks her for every drop-in date. Its session keeps "Request
    /// Drop-In" and "Tara will confirm each date."; any other says "Drop In",
    /// and the confirm line shows there only while one of the child's dates
    /// waits for her (a full day). The space line stays on all. Words John
    /// approved 2026-12-13. Read as the view reads them: the decoded session
    /// row and the child's decoded bookings through dropinRows.
    func testDropinButtonFollowsTheProgramsApproval() throws {
        let asks = try session(sessionJSON(needsApproval: true))
        let open = try session(sessionJSON(needsApproval: false))
        let now = utc("2027-01-05T12:00:00Z")
        let none = try bookings([])
        let approvedOnly = try bookings([booking(kind: "dropin", date: "2027-01-11", status: "approved")])
        let oneWaiting = try bookings([booking(kind: "dropin", date: "2027-01-11", status: "approved"),
                                       booking(kind: "dropin", date: "2027-01-25", status: "requested")])
        let siblingWaiting = try bookings([booking(kind: "dropin", child: sibling, date: "2027-01-25", status: "requested")])
        func line(_ s: JuniorSession, _ b: [JuniorBooking]) -> Bool {
            JuniorSessionPlan.showsDropinConfirmLine(s, rows: JuniorSessionPlan.dropinRows(s, child: child, bookings: b, now: now))
        }
        XCTAssertEqual(JuniorSessionCopy.dropinButton(needsApproval: asks.needsApproval), "Request Drop-In")
        XCTAssertTrue(line(asks, none), "a program that needs approval always says Tara confirms")
        XCTAssertEqual(JuniorSessionCopy.dropinButton(needsApproval: open.needsApproval), "Drop In")
        XCTAssertFalse(line(open, none), "no approval needed, nothing asked: no confirm line")
        XCTAssertFalse(line(open, approvedOnly), "an approved date waits for nobody")
        XCTAssertTrue(line(open, oneWaiting), "a date waiting for Tara under Drop In brings the line back")
        XCTAssertFalse(line(open, siblingWaiting), "another child's waiting date is not this card's")
        XCTAssertEqual(JuniorSessionCopy.dropinConfirmLine, "Tara will confirm each date.")
        XCTAssertEqual(JuniorSessionCopy.dropinSpaceLine, "Drop-ins are only when there is space.")
    }

    // MARK: - Can't Attend

    func testCantAttendDates() throws {
        let s = try session(sessionJSON(signupStatus: "in"))
        let rows = try bookings([
            booking(kind: "session", id: UUID(), status: "canceled", cantAttend: ["2027-02-01"]),
            booking(kind: "session", id: signupId, status: "in", cantAttend: ["2027-01-25"]),
        ])
        let now = utc("2027-01-20T12:00:00Z")
        XCTAssertEqual(JuniorSessionPlan.cantAttendReported(s, bookings: rows), ["2027-01-25"])
        XCTAssertEqual(JuniorSessionPlan.cantAttendDatesOffered(s, bookings: rows, now: now),
                       ["2027-02-01", "2027-02-08", "2027-02-22", "2027-03-01", "2027-03-08"])
        XCTAssertEqual(JuniorSessionWords.cantAttendLine("2027-01-25"), "Can't Attend: Mon, Jan 25")
    }

    // MARK: - the family's bookings

    func testFamilyBookingsKeepSessionsInAndDropinsStillToCome() throws {
        let rows = try bookings([
            booking(kind: "session", id: signupId, status: "in"),
            booking(kind: "session", status: "canceled"),
            booking(kind: "dropin", date: "2027-02-01", status: "requested"),
            booking(kind: "dropin", date: "2027-01-11", status: "approved"),
            booking(kind: "dropin", date: "2027-02-08", status: "declined"),
            booking(kind: "dropin", date: "2027-02-22", status: "canceled"),
            booking(kind: "dropin", child: sibling, date: "2027-03-01", status: "approved", first: "Ben"),
        ])
        let kept = JuniorSessionPlan.familyBookings(rows, now: utc("2027-01-20T12:00:00Z"))
        XCTAssertEqual(kept.map(\.classDate), [nil, "2027-02-01", "2027-03-01"])
        XCTAssertEqual(kept.map(JuniorSessionWords.bookingTitle), ["Ava, Red Dot", "Ava, Red Dot", "Ben, Red Dot"])
        XCTAssertEqual(kept.map(JuniorSessionWords.bookingWhen), ["Mondays at 4:00 PM", "Mon, Feb 1 at 4:00 PM", "Mon, Mar 1 at 4:00 PM"])
    }

    /// On Home since Tara's ask of 2026-12-28, so a session that is over must
    /// go, and a camp of one day must not read "Mondays".
    func testAFinishedSessionLeavesTheListAndAOneDayCampNamesItsDay() throws {
        let rows = try bookings([
            booking(kind: "session", status: "in", first: "Over", days: ("2026-10-05", "2027-01-18")),
            booking(kind: "session", status: "in", first: "Today", days: ("2027-01-25", "2027-01-25")),
            booking(kind: "session", status: "in", first: "On", days: ("2027-01-11", "2027-03-08")),
            booking(kind: "session", status: "in", first: "Old server"),
        ])
        func names(_ at: String) -> [String] {
            JuniorSessionPlan.familyBookings(rows, now: utc(at)).map(\.childFirstName)
        }
        // 2027-01-25 16:00 EST = 21:00 UTC.
        XCTAssertEqual(names("2027-01-25T20:59:59Z"), ["Today", "On", "Old server"])
        XCTAssertEqual(names("2027-01-25T21:00:00Z"), ["On", "Old server"])
        XCTAssertEqual(rows.map(JuniorSessionWords.bookingWhen),
                       ["Mondays at 4:00 PM", "Mon, Jan 25 at 4:00 PM", "Mondays at 4:00 PM", "Mondays at 4:00 PM"])
    }

    // MARK: - words

    func testSessionLines() throws {
        let s = try session(sessionJSON())
        XCTAssertEqual(JuniorSessionWords.datesLine(s), "Mondays, Jan 11 to Mar 8")
        XCTAssertEqual(JuniorSessionWords.timesLine(s), "4:00 PM – 5:00 PM")
        XCTAssertEqual(JuniorSessionWords.daysOffLine(s), "Days off: Jan 18, Feb 15")
        XCTAssertEqual(JuniorSessionWords.classDay("2027-01-11"), "Mon, Jan 11")
    }

    /// The server picks member or non-member; the page shows what it sent.
    func testPricesAreTheServersForThisFamily() throws {
        let member = try session(sessionJSON(price: 18000, dropin: 2250))
        let nonMember = try session(sessionJSON(price: 20000, dropin: 2500))
        XCTAssertEqual(JuniorSessionWords.pricesLine(member), "Session: $180, Drop-in: $22.50")
        XCTAssertEqual(JuniorSessionWords.pricesLine(nonMember), "Session: $200, Drop-in: $25")
    }

    /// A phone in California still reads Charlotte's clock, and a date-only
    /// value never moves a day.
    func testWordsOnAPhoneOutsideNewYork() throws {
        for zone in ["America/Los_Angeles", "Pacific/Kiritimati", "Pacific/Pago_Pago"] {
            phone(in: zone)
            XCTAssertEqual(TimeZone.current.identifier, zone, "the fixture: the phone is in \(zone)")
            XCTAssertEqual(JuniorSessionWords.classDay("2027-01-11"), "Mon, Jan 11", zone)
            XCTAssertEqual(JuniorSessionWords.wallTime("16:00:00"), "4:00 PM", zone)
            XCTAssertEqual(JuniorSessionWords.opensLine(utc("2026-12-15T13:00:00Z")), "Registration opens Tue, Dec 15, 8:00 AM", zone)
            XCTAssertFalse(JuniorClock.hasStarted(date: "2027-01-25", time: "16:00:00", now: utc("2027-01-25T20:59:59Z")), zone)
        }
    }

    // MARK: - refusals, in the members' site's words

    private func line(_ code: String) -> String? {
        JuniorSessionPlan.outcome(for: PostgrestError(code: "P0001", message: code)).notice
    }

    func testEveryRefusalReachesItsLine() {
        let cases: [(String, String)] = [
            ("card_required", "Add a card on your Profile to register."),
            ("junior_waiver_required", "Sign the waiver first."),
            ("junior_waiver_not_available", "The waiver isn't available yet."),
            ("session_full", "That session is full now."),
            ("program_approval_required", "Ask Tara for approval first."),
            ("registration_not_open", "Registration isn't open yet."),
            ("dropin_only", "This session is drop-in only."),
            ("session_over", "Registration has closed for this session."),
            ("session_canceled", "This session has been canceled."),
            ("class_started", "That class has already started."),
            ("dropin_declined", "Tara declined one of those dates."),
            ("session_not_found", "That just changed. Here's the latest."),
            ("not_a_class_date", "That just changed. Here's the latest."),
            ("dropin_not_open", "That just changed. Here's the latest."),
            ("dropin_not_open_yet", "That just changed. Here's the latest."),
            ("not_signed_up", "That just changed. Here's the latest."),
            ("signup_not_open", "That just changed. Here's the latest."),
            ("signup_declined", "That just changed. Here's the latest."),
            ("dates_required", "That didn't save. Check your connection and try again."),
        ]
        for (code, want) in cases { XCTAssertEqual(line(code), want, code) }
    }

    func testAlreadySignedUpSaysNothing() {
        XCTAssertNil(line("already_signed_up"), "the reload shows You're In!")
    }

    func testWhereEachRefusalSendsTheParent() {
        func reopens(_ e: Error) -> JuniorSessionPlan.Reopen? { JuniorSessionPlan.outcome(for: e).reopens }
        XCTAssertEqual(reopens(PostgrestError(code: "P0001", message: "card_required")), .card)
        XCTAssertEqual(reopens(PostgrestError(hint: "insufficient_funds", code: "P0001", message: "card_declined")), .cardDeclined)
        XCTAssertEqual(reopens(PostgrestError(code: "P0001", message: "junior_waiver_required")), .waiver)
        XCTAssertNil(reopens(PostgrestError(code: "P0001", message: "session_full")))
    }

    func testADeclinedCardSaysWhy() {
        let e = PostgrestError(hint: "insufficient_funds", code: "P0001", message: "card_declined")
        XCTAssertEqual(JuniorSessionPlan.outcome(for: e).notice, CardDecline.line("insufficient_funds"))
        XCTAssertTrue(JuniorSessionPlan.outcome(for: e).notice?.hasPrefix("Declined: ") == true)
    }

    func testNoSignalIsNotARefusal() {
        XCTAssertEqual(JuniorSessionPlan.outcome(for: URLError(.notConnectedToInternet)).notice,
                       "Couldn't reach the server. Check your connection.")
        XCTAssertNil(JuniorSessionPlan.outcome(for: CancellationError()).notice)
    }

    /// The card redraws at the opening and at each class's start, 4:00 PM
    /// New York (21:00 UTC in January).
    func testTheCardRedrawsAtTheOpeningAndEachClass() throws {
        let s = try session(sessionJSON(classDates: ["2027-01-11", "2027-03-08"]))
        let iso = ISO8601DateFormatter()
        let opens = iso.date(from: "2026-12-15T13:00:00Z")!, first = iso.date(from: "2027-01-11T21:00:00Z")!
        let moments = JuniorSessionPlan.moments(s, after: iso.date(from: "2026-12-01T00:00:00Z")!)
        XCTAssertEqual(Array(moments.prefix(2)), [opens, first])
        XCTAssertEqual(JuniorSessionPlan.moments(s, after: iso.date(from: "2027-06-01T00:00:00Z")!), [])
    }

    // MARK: - the card step's sentence (Tara, 2026-12-02)

    func testTheJuniorsSentenceIsTaras() {
        XCTAssertEqual(CardPolicy.juniors.line,
                       "Your card will be charged on the first day of your scheduled clinic(s) you have registered for")
    }

    /// Adults (a clinic's Register or Accept, Profile) keep the clinic sentence.
    func testClinicsKeepTheClinicSentence() {
        XCTAssertEqual(CardPolicy.clinics.line,
                       "Your card will only be charged after a clinic you attended, a late cancellation or no-show. Cancel at least 3 hours before clinic and you will not be charged.")
        XCTAssertNotEqual(CardPolicy.clinics.line, CardPolicy.juniors.line)
    }

    // Tara's phone, Action Needed (decision 0063): a waiting drop-in as
    // admin_junior_dropins returns it (20261203000003's columns, extra ones
    // ignored), in her laptop's words with the age. 2027-01-11 is a Monday.
    func testTarasDropinRequestDecodesAndReads() throws {
        let json = """
        [{"dropin_id":"00000000-0000-0000-0000-0000000000d1","session_id":"00000000-0000-0000-0000-0000000000a1",
          "program_name":"Red Dot","class_date":"2027-01-11","starts_at":"2027-01-11T21:00:00+00:00",
          "child_id":"00000000-0000-0000-0000-0000000000c1","child_first_name":"Quinn","child_last_name":"Brown","age":5,
          "parent_account_id":"00000000-0000-0000-0000-0000000000b1","parent_first_name":"Sarah","parent_last_name":"Brown",
          "parent_phone":"704-555-0102","status":"requested","was_member":true,"price_cents":2000,"price_set_by_admin":false,
          "no_show":false,"fee_state":"not_charged","payment_id":null,"failure_code":null,
          "requested_at":"2027-01-05T15:00:00+00:00","decided_at":null},
         {"dropin_id":"00000000-0000-0000-0000-0000000000d2","program_name":"Orange","class_date":"2027-01-12",
          "child_first_name":"Ava","child_last_name":"Lee","age":null,"parent_first_name":null,"parent_last_name":"",
          "status":"approved"}]
        """
        let rows = try JSONDecoder().decode([AdminDropinRequest].self, from: Data(json.utf8))
        XCTAssertEqual(rows.count, 2)
        // 21:00 UTC on Jan 11 is 4:00 PM in Charlotte (EST).
        XCTAssertEqual(rows[0].line, "Quinn Brown (5) asked to drop in to Red Dot on Mon, Jan 11, 4:00 PM")
        XCTAssertEqual(rows[0].parentName, "Sarah Brown")
        XCTAssertTrue(rows[0].isRequest)
        // No starts_at: the class date alone.
        XCTAssertEqual(rows[1].line, "Ava Lee asked to drop in to Orange on Tue, Jan 12")
        XCTAssertNil(rows[1].parentName)
        XCTAssertFalse(rows[1].isRequest)
        // Open until the class starts, not after (spec 02).
        let start = try XCTUnwrap(JuniorClock.moment("2027-01-11T21:00:00+00:00"))
        XCTAssertTrue(rows[0].isOpen(now: start.addingTimeInterval(-60)))
        XCTAssertFalse(rows[0].isOpen(now: start))
        XCTAssertFalse(rows[1].isOpen(now: start.addingTimeInterval(-86_400 * 30)), "an approved one is not a request")
    }

    // Text Tara for Faster Approval (spec 02; John's B1, 2026-12-11): the
    // words as approved, worked out by hand. 2027-01-11 and 2027-01-18 and
    // 2027-01-25 are Mondays; 16:00 is 4:00 PM.
    func testTextTaraWordsForOneAndSeveralDates() {
        XCTAssertEqual(JuniorSessionCopy.textTaraButton, "Text Tara for Faster Approval")
        XCTAssertEqual(JuniorSessionCopy.textTaraBody(child: "Quinn", program: "Red Dot",
                                                      dates: ["2027-01-11"], startTime: "16:00:00"),
                       "Hi Tara, I asked for Quinn to drop in to Red Dot on Mon Jan 11 at 4:00 PM.")
        XCTAssertEqual(JuniorSessionCopy.textTaraBody(child: "Quinn", program: "Red Dot",
                                                      dates: ["2027-01-18", "2027-01-11"], startTime: "16:00:00"),
                       "Hi Tara, I asked for Quinn to drop in to Red Dot on Mon Jan 11 and Mon Jan 18 at 4:00 PM.")
        XCTAssertEqual(JuniorSessionCopy.textTaraBody(child: "Quinn", program: "Red Dot",
                                                      dates: ["2027-01-25", "2027-01-11", "2027-01-18"], startTime: "09:30:00"),
                       "Hi Tara, I asked for Quinn to drop in to Red Dot on Mon Jan 11, Mon Jan 18 and Mon Jan 25 at 9:30 AM.")
    }

    // The Messages link: To +1 and the number, the text percent-encoded so
    // an "&" in a program name cannot end the body early.
    func testTextTaraLinkGoesToHerNumberWithTheText() throws {
        let url = try XCTUnwrap(JuniorSessionCopy.textTaraURL(phone: "7045550199", body: "Hi Tara, A & B at 4:00 PM."))
        XCTAssertEqual(url.absoluteString, "sms:+17045550199&body=Hi%20Tara,%20A%20%26%20B%20at%204:00%20PM.")
        XCTAssertEqual(JuniorSessionCopy.textTaraURL(phone: "17045550199", body: "x")?.absoluteString, "sms:+17045550199&body=x")
        XCTAssertNil(JuniorSessionCopy.textTaraURL(phone: "5550199", body: "x"), "not a US number")
        XCTAssertNil(JuniorSessionCopy.textTaraURL(phone: "27045550199", body: "x"), "eleven digits not starting 1")
    }

    // Text Tara asks only about dates still requested whose class has not
    // started: 16:00 on 2027-01-11 in Charlotte is 21:00 UTC (EST).
    func testTextTaraLeavesOutStartedAndAnsweredDates() throws {
        let rows = [
            JuniorDropinRow(id: UUID(), date: "2027-01-11", status: .requested, canCancel: false),
            JuniorDropinRow(id: UUID(), date: "2027-01-18", status: .requested, canCancel: true),
            JuniorDropinRow(id: UUID(), date: "2027-01-25", status: .approved, canCancel: true),
            JuniorDropinRow(id: UUID(), date: "2027-02-01", status: .declined, canCancel: false),
        ]
        let start = try XCTUnwrap(JuniorClock.moment("2027-01-11T21:00:00+00:00"))
        XCTAssertEqual(JuniorSessionPlan.textTaraDates(rows, startTime: "16:00:00", now: start.addingTimeInterval(-60)),
                       ["2027-01-11", "2027-01-18"])
        XCTAssertEqual(JuniorSessionPlan.textTaraDates(rows, startTime: "16:00:00", now: start), ["2027-01-18"])
    }
}
