import XCTest
@testable import FXETennis

/// A pro's juniors classes (decision 0068), from Tara's spec 05: "Pros can
/// see child names, ages and parent contact information; mark Came /
/// No-show; see reported absences and cancellations ... Keep pending
/// requests separate from confirmed attendees."
final class ProJuniorsTests: XCTestCase {
    private let iso = ISO8601DateFormatter()
    private let session = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    private let other = UUID(uuidString: "00000000-0000-0000-0000-0000000000A2")!

    private func row(_ sid: UUID, date: String = "2026-12-14", start: String = "2026-12-14T21:00:00Z",
                     kind: String?, first: String = "Ava", last: String = "Lee", age: Int? = 8,
                     absent: Bool = false, noShow: Bool = false, id: UUID = UUID()) -> ProJuniorRow {
        let s = iso.date(from: start)!
        return ProJuniorRow(sessionId: sid, programName: "Orange Dot", sessionTitle: "Winter", classDate: date,
                            startsAt: s, endsAt: s.addingTimeInterval(3600),
                            kind: kind, rowId: kind == nil ? nil : id, childId: kind == nil ? nil : UUID(),
                            firstName: kind == nil ? nil : first, lastName: kind == nil ? nil : last,
                            age: kind == nil ? nil : age,
                            parentFirstName: "Maria", parentLastName: "Lee", parentPhone: "704-555-0102",
                            absent: kind == nil ? nil : absent, noShow: kind == nil ? nil : noShow)
    }

    /// Session and Drop-In are coming, by name; Requested and Canceled are
    /// apart, Requested first.
    func testComingAndPendingKeptApart() {
        let classes = ProJuniors.classes([
            row(session, kind: "canceled", first: "Zed", last: "Ames"),
            row(session, kind: "dropin", first: "Bo", last: "Fox"),
            row(session, kind: "requested", first: "Cy", last: "Ng"),
            row(session, kind: "session", first: "Al", last: "Diaz", absent: true),
        ])
        XCTAssertEqual(classes.count, 1)
        XCTAssertEqual(classes[0].coming.map(\.name), ["Al Diaz", "Bo Fox"])
        XCTAssertEqual(classes[0].coming.map(\.kind.label), ["Session", "Drop-In"])
        XCTAssertEqual(classes[0].coming.map(\.absent), [true, false])
        XCTAssertEqual(classes[0].others.map(\.name), ["Cy Ng", "Zed Ames"])
        XCTAssertEqual(classes[0].others.map(\.kind.label), ["Requested", "Canceled"])
    }

    /// A class nobody is on yet is still a class, with nobody coming.
    func testEmptyClassStays() {
        let classes = ProJuniors.classes([row(session, kind: nil)])
        XCTAssertEqual(classes.count, 1)
        XCTAssertTrue(classes[0].coming.isEmpty)
        XCTAssertTrue(classes[0].others.isEmpty)
    }

    /// One session on two dates is two classes, earliest first.
    func testOneSessionTwoDatesTwoClasses() {
        let classes = ProJuniors.classes([
            row(session, date: "2026-12-21", start: "2026-12-21T21:00:00Z", kind: "session"),
            row(session, date: "2026-12-14", start: "2026-12-14T21:00:00Z", kind: "session"),
        ])
        XCTAssertEqual(classes.map(\.classDate), ["2026-12-14", "2026-12-21"])
    }

    /// The same row twice (a retried page) is one child.
    func testDuplicateRowOnce() {
        let id = UUID()
        let classes = ProJuniors.classes([row(session, kind: "session", id: id), row(session, kind: "session", id: id)])
        XCTAssertEqual(classes[0].coming.count, 1)
    }

    /// Came / No-show only on today's class, once it has started.
    func testMarkOnlyTodayOnceStarted() {
        let c = ProJuniors.classes([row(session, kind: "session")])[0]
        let start = iso.date(from: "2026-12-14T21:00:00Z")!
        XCTAssertFalse(ProJuniors.canMark(c, isToday: true, now: start.addingTimeInterval(-60)))
        XCTAssertTrue(ProJuniors.canMark(c, isToday: true, now: start))
        XCTAssertFalse(ProJuniors.canMark(c, isToday: false, now: start.addingTimeInterval(60)))
    }

    /// A day with only a juniors class is a day of the pro's week, and a day
    /// with both keeps both.
    func testJuniorsOnlyDayIsADay() {
        let now = iso.date(from: "2026-12-14T15:00:00Z")!   // 10:00 New York, Monday
        let clinicStart = iso.date(from: "2026-12-14T14:00:00Z")!
        let clinic = ProTodayRow(clinicId: other, clinicName: "Coed", startsAt: clinicStart,
                                 endsAt: clinicStart.addingTimeInterval(3600), registrationId: nil, firstName: nil,
                                 lastName: nil, courtNumber: nil, noShow: nil, lateCancel: nil)
        let days = ProToday.days([clinic], juniors: [
            row(session, kind: "session"),
            row(session, date: "2026-12-16", start: "2026-12-16T21:00:00Z", kind: "session"),
        ], now: now)
        XCTAssertEqual(days.map(\.title), ["Today", "Wednesday, Dec 16"])
        XCTAssertEqual(days.map(\.clinics.count), [1, 0])
        XCTAssertEqual(days.map(\.juniors.count), [1, 1])
    }

    /// The juniors refusals read as the clinic ones do: never about money.
    func testRefusalsInWords() {
        for e in ["class_not_started", "dropin_not_approved", "signup_not_found", "not_a_class_date"] {
            XCTAssertEqual(ProToday.message(forDescription: e), ProToday.changedUnderYou, e)
        }
        XCTAssertEqual(ProToday.message(forDescription: "clinic_locked"), ProToday.onlyTara)
    }

    func testAgeLine() {
        XCTAssertEqual(ProJuniors.ageLine(8), "Age 8")
        XCTAssertNil(ProJuniors.ageLine(nil))
    }
}
