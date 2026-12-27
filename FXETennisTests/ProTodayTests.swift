import XCTest
@testable import FXETennis

/// A pro's Today tab (decision 0025): the pure rules, from the rule. Tara:
/// "Let the pros see who is coming to the clinics that day ... See anything
/// financial at all" (she means: not see).
final class ProTodayTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let early = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    private let late = UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!

    private func row(_ clinic: UUID, _ name: String, startsIn hours: Double,
                     reg: UUID? = UUID(), first: String? = "Ann", last: String? = "Lee",
                     court: Int? = nil, noShow: Bool? = false) -> ProTodayRow {
        ProTodayRow(clinicId: clinic, clinicName: name,
                    startsAt: now.addingTimeInterval(hours * 3600),
                    endsAt: now.addingTimeInterval(hours * 3600 + 3600),
                    registrationId: reg, firstName: reg == nil ? nil : first, lastName: reg == nil ? nil : last,
                    courtNumber: reg == nil ? nil : court, noShow: reg == nil ? nil : noShow)
    }

    private func clinic(startsIn hours: Double, kind: String? = nil) -> ProTodayClinic {
        var r = row(early, "Morning", startsIn: hours)
        r.kind = kind
        return ProToday.group([r])[0]
    }

    // MARK: - the week (20261107000002)

    /// New York days, worked by hand. 2026-11-07 14:00 New York is
    /// 19:00Z (EST). Clinics: 23:30 New York tonight (04:30Z on the 8th, the
    /// next UTC day but still today in New York), 9:00 tomorrow, and 9:00 on
    /// Wednesday the 11th.
    func testTheWeekIsNewYorkDaysTodayFirst() {
        let iso = ISO8601DateFormatter()
        let now = iso.date(from: "2026-11-07T19:00:00Z")!
        func at(_ s: String, _ id: UUID, _ name: String) -> ProTodayRow {
            let start = iso.date(from: s)!
            return ProTodayRow(clinicId: id, clinicName: name, startsAt: start, endsAt: start.addingTimeInterval(3600),
                               registrationId: UUID(), firstName: "Ann", lastName: "Lee",
                               courtNumber: nil, noShow: false)
        }
        let wed = UUID()
        let days = ProToday.days([
            at("2026-11-11T14:00:00Z", wed, "Wednesday Drill"),
            at("2026-11-08T04:30:00Z", early, "Late Tonight"),
            at("2026-11-08T14:00:00Z", late, "Sunday Morning"),
        ], now: now)
        XCTAssertEqual(days.map(\.title), ["Today", "Tomorrow", "Wednesday, Nov 11"])
        XCTAssertEqual(days.map(\.isToday), [true, false, false])
        XCTAssertEqual(days.map { $0.clinics.map(\.name) }, [["Late Tonight"], ["Sunday Morning"], ["Wednesday Drill"]])
    }

    func testTheWeeksRefusalReadsAsChangedUnderYou() {
        XCTAssertEqual(ProToday.message(for: refusal("not_this_week")), ServerRefusal.changedUnderYou)
    }

    // MARK: - grouping

    func testRowsGroupIntoClinicsEarliestFirst() {
        let clinics = ProToday.group([
            row(late, "Evening", startsIn: 6, first: "Bo", last: "Diaz"),
            row(early, "Morning", startsIn: -2, first: "Cy", last: "Ng"),
            row(late, "Evening", startsIn: 6, first: "Al", last: "Fox"),
        ])
        XCTAssertEqual(clinics.map(\.name), ["Morning", "Evening"])
        XCTAssertEqual(clinics.map { $0.players.count }, [1, 2])
    }

    func testAClinicNobodyIsInYetIsStillListed() {
        // pro_today() sends such a clinic as one row with no registration.
        let clinics = ProToday.group([row(early, "Morning", startsIn: 1, reg: nil)])
        XCTAssertEqual(clinics.count, 1)
        XCTAssertEqual(clinics.first?.players, [])
    }

    func testPlayersInCourtOrderNoCourtLast() {
        let clinics = ProToday.group([
            row(early, "Morning", startsIn: 1, first: "Zed", last: "Adams", court: nil),
            row(early, "Morning", startsIn: 1, first: "Amy", last: "Young", court: 3),
            row(early, "Morning", startsIn: 1, first: "Bea", last: "Moss", court: 1),
        ])
        XCTAssertEqual(clinics.first?.players.map(\.name), ["Bea Moss", "Amy Young", "Zed Adams"])
    }

    func testSameCourtByLastNameThenFirstName() {
        let clinics = ProToday.group([
            row(early, "Morning", startsIn: 1, first: "Sam", last: "Lee", court: 2),
            row(early, "Morning", startsIn: 1, first: "Ana", last: "Lee", court: 2),
            row(early, "Morning", startsIn: 1, first: "Kim", last: "Cho", court: 2),
        ])
        XCTAssertEqual(clinics.first?.players.map(\.name), ["Kim Cho", "Ana Lee", "Sam Lee"])
    }

    func testTheSameRegistrationTwiceIsOnePlayer() {
        let reg = UUID()
        let clinics = ProToday.group([
            row(early, "Morning", startsIn: 1, reg: reg),
            row(early, "Morning", startsIn: 1, reg: reg),
        ])
        XCTAssertEqual(clinics.first?.players.count, 1)
    }

    func testTheNoShowFlagTravels() {
        let clinics = ProToday.group([row(early, "Morning", startsIn: -1, noShow: true)])
        XCTAssertEqual(clinics.first?.players.first?.noShow, true)
    }

    /// The column names are the contract with pro_today(); a rename on either
    /// side must fail here, not on Tara's pros at the courts.
    func testDecodesTheServerRowIncludingAnEmptyClinic() throws {
        let json = """
        [{"clinic_id":"00000000-0000-0000-0000-00000000000A","clinic_name":"Today Drill",
          "starts_at":"2026-09-28T04:30:00Z","ends_at":"2026-09-28T05:30:00Z",
          "registration_id":"00000000-0000-0000-0000-0000000000C1","first_name":"Lena","last_name":"Brooks",
          "court_number":1,"no_show":false,"late_cancel":false},
         {"clinic_id":"00000000-0000-0000-0000-00000000000B","clinic_name":"Nobody Yet",
          "starts_at":"2026-09-28T16:00:00Z","ends_at":"2026-09-28T17:00:00Z",
          "registration_id":null,"first_name":null,"last_name":null,
          "court_number":null,"no_show":null,"late_cancel":null}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rows = try decoder.decode([ProTodayRow].self, from: Data(json.utf8))
        let clinics = ProToday.group(rows)
        XCTAssertEqual(clinics.map(\.name), ["Today Drill", "Nobody Yet"])
        XCTAssertEqual(clinics[0].players.map(\.name), ["Lena Brooks"])
        XCTAssertEqual(clinics[0].players.first?.court, 1)
        XCTAssertEqual(clinics[1].players, [])
    }

    /// Decision 0066: the rating rides from pro_today's adult_rating to the
    /// player on the row; an old server (no column) decodes as unrated.
    func testTheRatingTravelsAndAnOldServerIsUnrated() throws {
        let json = """
        [{"clinic_id":"00000000-0000-0000-0000-00000000000A","clinic_name":"Today Drill",
          "starts_at":"2026-09-28T04:30:00Z","ends_at":"2026-09-28T05:30:00Z",
          "registration_id":"00000000-0000-0000-0000-0000000000C1","first_name":"Lena","last_name":"Brooks",
          "court_number":1,"no_show":false,"late_cancel":false,"adult_rating":3.5},
         {"clinic_id":"00000000-0000-0000-0000-00000000000A","clinic_name":"Today Drill",
          "starts_at":"2026-09-28T04:30:00Z","ends_at":"2026-09-28T05:30:00Z",
          "registration_id":"00000000-0000-0000-0000-0000000000C2","first_name":"Al","last_name":"Avery",
          "court_number":2,"no_show":false,"late_cancel":false}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let players = ProToday.group(try decoder.decode([ProTodayRow].self, from: Data(json.utf8)))[0].players
        XCTAssertEqual(players.map(\.rating), [3.5, nil])
    }

    /// Tara, 2026-12-10: "Pros should see if players are members or
    /// nonmembers (along with rating)". is_member rides to the row; an old
    /// server (no column) shows neither word.
    func testMemberStatusTravelsAndAnOldServerSaysNothing() throws {
        let json = """
        [{"clinic_id":"00000000-0000-0000-0000-00000000000A","clinic_name":"Today Drill",
          "starts_at":"2026-09-28T04:30:00Z","ends_at":"2026-09-28T05:30:00Z",
          "registration_id":"00000000-0000-0000-0000-0000000000C1","first_name":"Lena","last_name":"Brooks",
          "court_number":1,"no_show":false,"late_cancel":false,"adult_rating":3.5,"is_member":true},
         {"clinic_id":"00000000-0000-0000-0000-00000000000A","clinic_name":"Today Drill",
          "starts_at":"2026-09-28T04:30:00Z","ends_at":"2026-09-28T05:30:00Z",
          "registration_id":"00000000-0000-0000-0000-0000000000C2","first_name":"Al","last_name":"Avery",
          "court_number":2,"no_show":false,"late_cancel":false,"is_member":false},
         {"clinic_id":"00000000-0000-0000-0000-00000000000A","clinic_name":"Today Drill",
          "starts_at":"2026-09-28T04:30:00Z","ends_at":"2026-09-28T05:30:00Z",
          "registration_id":"00000000-0000-0000-0000-0000000000C3","first_name":"Bo","last_name":"Cole",
          "court_number":3,"no_show":false,"late_cancel":false}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let players = ProToday.group(try decoder.decode([ProTodayRow].self, from: Data(json.utf8)))[0].players
        XCTAssertEqual(players.map { ProToday.memberLine($0.isMember) }, ["Member", "Non-member", nil])
    }

    // MARK: - Late cancel, where the server would accept it

    func testLateCancelNotOfferedBeforeTheCutoff() {
        XCTAssertFalse(ProToday.canLateCancel(clinic(startsIn: 3), cutoffHours: 3, now: now))
    }

    func testLateCancelOfferedInsideTheCutoff() {
        XCTAssertTrue(ProToday.canLateCancel(clinic(startsIn: 3 - 1.0 / 3600), cutoffHours: 3, now: now))
    }

    func testLateCancelOfferedAfterTheStart() {
        // Tara may record it afterwards; so may a pro, the same day.
        XCTAssertTrue(ProToday.canLateCancel(clinic(startsIn: -2), cutoffHours: 3, now: now))
    }

    /// Only Tara late-cancels a child, so a pro is not offered it: the server
    /// would refuse. A server that sends no kind keeps the button.
    func testLateCancelIsNotOfferedOnAJuniorClinic() {
        XCTAssertFalse(ProToday.canLateCancel(clinic(startsIn: -1, kind: "junior"), cutoffHours: 3, now: now))
        XCTAssertTrue(ProToday.canLateCancel(clinic(startsIn: -1, kind: "adult"), cutoffHours: 3, now: now))
        XCTAssertTrue(ProToday.canLateCancel(clinic(startsIn: -1), cutoffHours: 3, now: now))
    }

    func testKindDecodesAndMayBeMissing() throws {
        func json(_ extra: String) -> Data {
            Data(#"{"clinic_id":"00000000-0000-0000-0000-00000000000A","clinic_name":"Red Ball","starts_at":0,"ends_at":3600\#(extra)}"#.utf8)
        }
        XCTAssertEqual(try JSONDecoder().decode(ProTodayRow.self, from: json(#","kind":"junior""#)).kind, "junior")
        XCTAssertNil(try JSONDecoder().decode(ProTodayRow.self, from: json("")).kind)
    }

    /// Nobody came or missed a clinic that has not started.
    func testNoShowOnlyOnceStarted() {
        XCTAssertFalse(ProToday.canMarkNoShow(clinic(startsIn: 0.01), now: now))
        XCTAssertTrue(ProToday.canMarkNoShow(clinic(startsIn: 0), now: now))
        XCTAssertTrue(ProToday.canMarkNoShow(clinic(startsIn: -5), now: now))
    }

    // MARK: - refusals, in words

    func testTheServersRefusalsInWords() {
        XCTAssertEqual(ProToday.message(for: refusal("clinic_locked")), "Only Tara can change this.")
        XCTAssertEqual(ProToday.message(for: refusal("not_late_yet")), "Not late yet.")
        XCTAssertEqual(ProToday.message(for: refusal("clinic_canceled")), "That clinic is canceled.")
        XCTAssertEqual(ProToday.message(for: refusal("registration_not_in")), "That just changed. Here's the latest.")
        XCTAssertEqual(ProToday.message(for: refusal("not_today")), "That just changed. Here's the latest.")
        XCTAssertEqual(ProToday.message(for: URLError(.networkConnectionLost)),
                       "Couldn't reach the server. Check your connection.")
    }

    /// Whatever the server says, a pro is never told a player was charged.
    func testAProIsNeverToldAboutMoney() {
        for code in ["charged_refund_first", "clinic_locked", "already_charged", "payments_disabled",
                     "not_authorized", "no_card_on_file", "something else"] {
            let words = ProToday.message(for: refusal(code)).lowercased()
            for money in ["charge", "refund", "fee", "paid", "card", "$"] {
                XCTAssertFalse(words.contains(money), "\(code) became \"\(words)\", which mentions \(money)")
            }
        }
        XCTAssertEqual(ProToday.message(for: refusal("charged_refund_first")), "Only Tara can change this.")
    }

    // MARK: - who gets the tab

    private func account(_ role: String) -> Account {
        Account(id: UUID(), firstName: "A", lastName: "B", email: nil, phone: nil,
                accountType: "adult", role: role, cardBrand: nil, cardLast4: nil)
    }

    func testOnlyAProIsAPro() {
        XCTAssertTrue(account("pro").isPro)
        XCTAssertFalse(account("pro").isAdmin)
        XCTAssertFalse(account("admin").isPro)
        XCTAssertTrue(account("admin").isAdmin)
        XCTAssertFalse(account("member").isPro)
        XCTAssertFalse(account("member").isAdmin)
    }
}
