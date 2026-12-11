//
//  ProJuniors.swift
//  FXETennis
//
//  A pro's juniors classes (decision 0068, pro_junior_week, 20261210000001).
//  Tara's spec, section 05: "Pros can see child names, ages and parent
//  contact information; mark Came / No-show; see reported absences and
//  cancellations ... Keep pending requests separate from confirmed
//  attendees." The rows match pro_junior_week()'s columns one for one; the
//  database decides what a pro may read. Pure rules here, tested in
//  ProJuniorsTests.
//

import Foundation

/// One row of pro_junior_week(): one child on one class date, or, for a class
/// nobody is on yet, the class alone with every child field nil.
struct ProJuniorRow: Decodable, Sendable, Equatable {
    let sessionId: UUID
    let programName: String
    let sessionTitle: String
    let classDate: String
    let startsAt: Date
    let endsAt: Date
    let kind: String?
    let rowId: UUID?
    let childId: UUID?
    let firstName: String?
    let lastName: String?
    let age: Int?
    let parentFirstName: String?
    let parentLastName: String?
    let parentPhone: String?
    let absent: Bool?
    let noShow: Bool?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case programName = "program_name"
        case sessionTitle = "session_title"
        case classDate = "class_date"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case kind
        case rowId = "row_id"
        case childId = "child_id"
        case firstName = "first_name"
        case lastName = "last_name"
        case age
        case parentFirstName = "parent_first_name"
        case parentLastName = "parent_last_name"
        case parentPhone = "parent_phone"
        case absent
        case noShow = "no_show"
    }
}

/// How a child is on a class: signed up, an approved drop-in, a drop-in
/// waiting for Tara, or a drop-in canceled.
enum ProJuniorKind: String, Sendable, Equatable {
    case session, dropin, requested, canceled
    /// A child a pro added courtside who is not in the app yet (spec 05,
    /// 20261210000005). A known child's walk-in is a Drop-In.
    case walkin

    /// Tara's words: "Session" and "Drop-In" (spec 05, "School-year rosters
    /// also show Session or Drop-In"); the other two are the drop-in words
    /// the parent sees (JuniorDropinStatus).
    var label: String {
        switch self {
        case .session: return "Session"
        case .dropin: return "Drop-In"
        case .requested: return JuniorDropinStatus.requested.label
        case .canceled: return JuniorDropinStatus.canceled.label
        case .walkin: return "Walk-In"
        }
    }

    /// Coming: on the class. A walk-in came, so it is coming too.
    var isComing: Bool { self == .session || self == .dropin || self == .walkin }
    /// The two the pro marks Came / No-show (pro_set_junior_no_show).
    var canMarkNoShow: Bool { self == .session || self == .dropin }
}

struct ProJuniorChild: Identifiable, Sendable, Equatable {
    /// The signup's id for a session child, the drop-in's for the rest: what
    /// pro_set_junior_no_show acts on.
    let id: UUID
    let kind: ProJuniorKind
    let firstName: String
    let lastName: String
    let age: Int?
    let parentFirstName: String?
    let parentLastName: String?
    let parentPhone: String?
    let absent: Bool
    let noShow: Bool

    var name: String { "\(firstName) \(lastName)" }
}

/// One session's class on one date.
struct ProJuniorClass: Identifiable, Sendable, Equatable {
    let sessionId: UUID
    let programName: String
    let classDate: String
    let startsAt: Date
    let endsAt: Date
    /// Session and Drop-In children: the ones coming.
    var coming: [ProJuniorChild]
    /// Requested and Canceled drop-ins, kept apart (spec 05).
    var others: [ProJuniorChild]

    var id: String { "\(sessionId.uuidString)|\(classDate)" }
}

enum ProJuniors {

    /// The rows as classes, earliest first. Coming children by last then
    /// first name; the others after, Requested before Canceled. The server
    /// sorts too; this does not rely on it.
    static func classes(_ rows: [ProJuniorRow]) -> [ProJuniorClass] {
        var byId: [String: ProJuniorClass] = [:]
        var order: [String] = []
        for row in rows {
            let key = "\(row.sessionId.uuidString)|\(row.classDate)"
            var c = byId[key] ?? ProJuniorClass(sessionId: row.sessionId, programName: row.programName,
                                                 classDate: row.classDate, startsAt: row.startsAt,
                                                 endsAt: row.endsAt, coming: [], others: [])
            if byId[key] == nil { order.append(key) }
            if let id = row.rowId, let kind = row.kind.flatMap(ProJuniorKind.init(rawValue:)) {
                let child = ProJuniorChild(
                    id: id, kind: kind, firstName: row.firstName ?? "", lastName: row.lastName ?? "",
                    age: row.age, parentFirstName: row.parentFirstName, parentLastName: row.parentLastName,
                    parentPhone: row.parentPhone, absent: row.absent ?? false, noShow: row.noShow ?? false)
                if kind.isComing {
                    if !c.coming.contains(where: { $0.id == id }) { c.coming.append(child) }
                } else if !c.others.contains(where: { $0.id == id }) {
                    c.others.append(child)
                }
            }
            byId[key] = c
        }
        return order.compactMap { byId[$0] }
            .map { c in
                var c = c
                c.coming.sort(by: nameOrder)
                c.others.sort { a, b in
                    if a.kind != b.kind { return a.kind == .requested }
                    return nameOrder(a, b)
                }
                return c
            }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }

    static func nameOrder(_ a: ProJuniorChild, _ b: ProJuniorChild) -> Bool {
        if a.lastName != b.lastName { return a.lastName < b.lastName }
        return a.firstName < b.firstName
    }

    /// Came / No-show is offered where the server accepts it: today's class,
    /// once it has started (pro_set_junior_no_show).
    static func canMark(_ c: ProJuniorClass, isToday: Bool, now: Date = .now) -> Bool {
        isToday && now >= c.startsAt
    }

    /// Add Walk-In is offered on today's classes (pro_add_walkin refuses
    /// any other day).
    static func canAddWalkin(isToday: Bool) -> Bool { isToday }

    /// A child not in the app needs both names, the parent and a phone
    /// (spec 05: "enter child name, parent name and parent phone").
    static func walkinReady(first: String, last: String, parent: String, phone: String) -> Bool {
        [first, last, parent, phone].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// pro_add_walkin refuses a longer note (note_too_long).
    static let walkinNoteLimit = 280

    /// The server's walk-in refusals in words; nil leaves the screen's own.
    static func walkinLine(_ text: String) -> String? {
        if text.contains("walkin_already_added") { return "That child is already on this class." }
        if text.contains("note_too_long") { return "Keep the note under \(walkinNoteLimit) characters." }
        if text.contains("name_too_long") { return "That name is too long." }
        if text.contains("try_again") { return "That just changed. Try again." }
        if text.contains("not_today") { return "Walk-ins are for today's class." }
        if text.contains("child_not_found") { return "Couldn't find that child." }
        if text.contains("dropin_declined") { return "Tara declined this child's drop-in today." }
        if text.contains("age_out_of_range") { return "Only Tara can add a child outside this program's ages." }
        return nil
    }

    /// "Age 8", or nothing when the birthday is unknown.
    static func ageLine(_ age: Int?) -> String? {
        age.map { "Age \($0)" }
    }
}

/// A child a pro can pick for a walk-in (pro_walkin_children): name, age and
/// parent only.
struct ProWalkinChild: Decodable, Identifiable, Sendable, Equatable {
    let id: UUID
    let firstName: String
    let lastName: String
    let age: Int?
    let parentFirstName: String?
    let parentLastName: String?

    enum CodingKeys: String, CodingKey {
        case id = "child_id"
        case firstName = "first_name"
        case lastName = "last_name"
        case age
        case parentFirstName = "parent_first_name"
        case parentLastName = "parent_last_name"
    }

    var name: String { "\(firstName) \(lastName)" }
}
