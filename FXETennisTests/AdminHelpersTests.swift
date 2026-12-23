import XCTest
@testable import FXETennis

/// The small pieces Tara's screens share.
@MainActor
final class AdminHelpersTests: XCTestCase {

    // MARK: - a switch (audit A1)

    func testASwitchThatDidNotSaveGoesBack() {
        var s = SavedSwitch(true)
        XCTAssertTrue(s.begin(false))
        XCTAssertFalse(s.shown)
        s.didFail(truth: nil)
        XCTAssertTrue(s.shown)
        XCTAssertTrue(s.begin(false), "she can try again")
        s.didSave()
        XCTAssertFalse(s.shown)
        XCTAssertFalse(s.saved)
    }

    /// The answer was lost, but the change went through.
    func testASwitchShowsWhatTheServerHoldsAfterALostAnswer() {
        var s = SavedSwitch(true)
        _ = s.begin(false)
        s.didFail(truth: false)
        XCTAssertFalse(s.shown)
    }

    func testASwitchSendsOneTapAtATime() {
        var s = SavedSwitch(false)
        XCTAssertFalse(s.begin(false), "no change")
        XCTAssertTrue(s.begin(true))
        XCTAssertFalse(s.begin(false), "one is already out")
    }

    // MARK: - failures (audit A3)

    func testAFailureStaysUntilItsOwnRowGoesThrough() {
        let ken = UUID(), ann = UUID()
        var f = ActionFailures()
        f.add(ken, who: "Ken", "No card on file for that player.")
        f.add(ann, "Not late yet.")
        XCTAssertEqual(f.lines.map(\.text), ["Ken: No card on file for that player.", "Not late yet."])
        f.clear(ann)
        XCTAssertEqual(f.lines.map(\.text), ["Ken: No card on file for that player."])
        f.add(ken, who: "Ken", "Already charged: refund it first.")
        XCTAssertEqual(f.lines.count, 1, "one line per row")
        f.clearAll()
        XCTAssertTrue(f.lines.isEmpty)
    }

    // MARK: - overlapping loads (audit A13)

    func testAnOlderLoadNeverDrawsOverANewerOne() {
        var loads = LatestLoad()
        let first = loads.start(), second = loads.start()
        XCTAssertTrue(loads.show(second))
        XCTAssertFalse(loads.show(first))
        let before = loads.start()
        loads.dropStarted()
        XCTAssertFalse(loads.show(before), "read before the change")
        XCTAssertTrue(loads.show(loads.start()))
    }

    // MARK: - search (audit A18)

    func testNobodyIsSaidOnlyForAnAnswer() async {
        let search = NameSearch<String>(pause: .zero)
        search.search("a") { _ in ["never"] }
        XCTAssertEqual(search.state, .idle)
        search.search("ann") { _ in [] }
        XCTAssertFalse(search.foundNobody, "still asking")
        await search.settle()
        XCTAssertTrue(search.foundNobody)
        search.search("anne") { _ in throw URLError(.timedOut) }
        await search.settle()
        XCTAssertFalse(search.foundNobody)
        XCTAssertEqual(search.error, "Couldn't reach the server. Check your connection.")
    }

    /// A search repeated after a save fails: the open player's row must not go
    /// from under their page. Another name's failure shows no old rows.
    func testAFailedRepeatKeepsTheRows() async {
        let search = NameSearch<String>(pause: .zero)
        search.search("ann") { _ in ["Ann"] }
        await search.settle()
        search.search("ann") { _ in throw URLError(.timedOut) }
        await search.settle()
        XCTAssertEqual(search.results, ["Ann"])
        XCTAssertNotNil(search.error)
        search.search("bob") { _ in throw URLError(.timedOut) }
        await search.settle()
        XCTAssertEqual(search.results, [])
    }

    func testTheLastSearchWins() async {
        let search = NameSearch<String>(pause: .zero)
        search.search("ann") { _ in try? await Task.sleep(for: .milliseconds(150)); return ["Ann"] }
        try? await Task.sleep(for: .milliseconds(30))
        search.search("bob") { _ in ["Bob"] }
        await search.settle()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(search.results, ["Bob"])
    }

    // MARK: - counts (audit A7, A19)

    func testCountsIncludeGuestsAndEveryClinicAsked() {
        let a = UUID(), b = UUID()
        func row(_ s: RegistrationStatus, paid: Bool = false) -> RosterCounts.Row { .init(clinicId: a, status: s, paid: paid) }
        let guest = ClinicGuest(id: UUID(), clinicId: a, firstName: "Gia", lastName: "X", courtNumber: nil)
        let counts = RosterCounts.tally(clinics: [a, b], rows: [row(.in_), row(.in_, paid: true), row(.pool), row(.responseNeeded)],
                                        guests: [guest])
        XCTAssertEqual(counts[a]?.taken, 3)
        XCTAssertEqual(counts[a]?.unpaid, 1)
        XCTAssertEqual(counts[a]?.pool, 1)
        XCTAssertEqual(counts[a]?.responseNeeded, 1)
        XCTAssertEqual(counts[b], RosterCounts())
    }

    // MARK: - who a message can go to (audit A9)

    func testUnpaidIsOfferedOnlyWithZelle() {
        XCTAssertEqual(MessageAudience.offered(zelleAllowed: false), [.everyone, .in_, .pool, .responseNeeded])
        XCTAssertTrue(MessageAudience.offered(zelleAllowed: true).contains(.unpaid))
    }

    // MARK: - rounds (audit A10)

    func testAPickWhoLeftComesOut() {
        let ken = UUID(), ann = UUID()
        let out = Rounds.dropGone([11: [ken, ann, nil, nil, nil, nil], 12: [nil, ken, nil, nil, nil, nil]],
                                  still: [RoundPerson(id: ken, name: "Ken", isGuest: false)])
        XCTAssertEqual(out.draft, [11: [ken, nil, nil, nil, nil, nil], 12: [nil, ken, nil, nil, nil, nil]])
        XCTAssertEqual(out.gone, [ann])
    }

    /// A cleared court and an open spot are written out as null: a missing key
    /// makes PostgREST look for another function and answer 404.
    func testNothingIsSentAsNull() throws {
        func object(_ v: some Encodable) throws -> [String: Any] {
            try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(v)) as? [String: Any])
        }
        let court = try object(AssignCourtParams(p_registration: UUID(), p_court: nil))
        XCTAssertTrue(court["p_court"] is NSNull)
        let round = try object(RoundCourtParams(p_clinic: UUID(), p_round: 1, p_court: 1, p_people: [nil, UUID()]))
        let people = try XCTUnwrap(round["p_people"] as? [Any])
        XCTAssertEqual(people.count, 2)
        XCTAssertTrue(people[0] is NSNull)
    }

    // MARK: - a child is not an adult (audit A21), walk-ins (A15)

    func testAJuniorReadsAsOne() {
        func player(_ kind: String, _ age: Int?) -> PlayerSearchResult {
            PlayerSearchResult(id: UUID(), firstName: "Ava", lastName: "Lee", kind: kind, age: age, adultRating: nil,
                               isMember: true, isActive: true, hasNotes: false, levelNote: nil, waiverAccepted: nil)
        }
        XCTAssertEqual(player("junior", 9).juniorLine, "Junior, 9")
        XCTAssertEqual(player("junior", nil).juniorLine, "Junior")
        XCTAssertNil(player("adult", 40).juniorLine)
    }

    func testAWalkInReadsAsOnTheLaptop() throws {
        let json = #"""
        [{"walkin_id":"00000000-0000-0000-0000-000000000001","session_id":"00000000-0000-0000-0000-000000000002",
          "program_name":"Orange Dot","class_date":"2027-01-11","starts_at":"2027-01-11T21:00:00+00:00",
          "child_first_name":"Zoe","child_last_name":"Newkid","parent_name":"Pat Newkid","parent_phone":"704-555-0199",
          "note":null,"added_by_name":"Sam Pro","added_at":"2027-01-11T21:05:00+00:00"}]
        """#
        let w = try JSONDecoder().decode([AdminWalkin].self, from: Data(json.utf8))[0]
        XCTAssertEqual(w.line, "Zoe Newkid walked in to Orange Dot on Mon, Jan 11, 4:00 PM")
        XCTAssertEqual(w.parentLine, "Parent: Pat Newkid, 704-555-0199")
    }
}
