//
//  ProRepository.swift
//  FXETennis
//
//  A pro's calls (decision 0025, migration 20260928600001; the week and
//  courts, 20261107000002). Same
//  convention as AdminRepository: a stateless enum; views never touch the
//  client directly.
//
//  SECURITY NOTE. Nothing here is a privilege boundary. pro_today(),
//  pro_set_no_show() and pro_mark_late_cancel() each ask is_pro() in the
//  database and refuse anyone else, and the two writes refuse any clinic that
//  is not today's in New York. A pro's account calling Tara's RPCs gets
//  not_authorized from every one of them (tests/sql/pro_role.sql, r4).
//
//  The two writes return nothing on purpose: Tara's versions return the whole
//  registrations row, which carries the price and the paid flag.
//

import Foundation
import Supabase

enum ProRepository {

    /// Today's published clinics and who is You're In! in each.
    static func today() async throws -> [ProTodayClinic] {
        let rows: [ProTodayRow] = try await supabase.rpc("pro_today").execute().value
        return ProToday.group(rows)
    }

    /// Today and the six days after it (pro_week, 20261107000002): the same
    /// columns as pro_today.
    static func week() async throws -> [ProTodayRow] {
        try await supabase.rpc("pro_week").execute().value
    }

    /// The juniors classes today and the six days after (pro_junior_week,
    /// decision 0068): each child with age, parent and phone.
    static func juniorWeek() async throws -> [ProJuniorRow] {
        try await supabase.rpc("pro_junior_week").execute().value
    }

    /// The children a pro can pick for a walk-in, two letters or more.
    static func walkinChildren(_ query: String) async throws -> [ProWalkinChild] {
        struct P: Encodable { let p_query: String }
        return try await supabase.rpc("pro_walkin_children", params: P(p_query: query)).execute().value
    }

    /// A walk-in on today's class: a child in the app by id, or one typed in
    /// (spec 05, 20261210000005). Every key is sent, nil as null: PostgREST
    /// picks the function by argument names.
    static func addWalkin(session: UUID, classDate: String, child: UUID?, first: String?, last: String?,
                          parent: String?, phone: String?, note: String?) async throws {
        struct P: Encodable {
            let p_session: UUID, p_date: String
            let p_child: UUID?, p_child_first: String?, p_child_last: String?
            let p_parent_name: String?, p_parent_phone: String?, p_note: String?
            enum CodingKeys: String, CodingKey {
                case p_session, p_date, p_child, p_child_first, p_child_last, p_parent_name, p_parent_phone, p_note
            }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(p_session, forKey: .p_session)
                try c.encode(p_date, forKey: .p_date)
                try c.encode(p_child, forKey: .p_child)
                try c.encode(p_child_first, forKey: .p_child_first)
                try c.encode(p_child_last, forKey: .p_child_last)
                try c.encode(p_parent_name, forKey: .p_parent_name)
                try c.encode(p_parent_phone, forKey: .p_parent_phone)
                try c.encode(p_note, forKey: .p_note)
            }
        }
        let clean: (String?) -> String? = { v in
            let t = v?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        try await supabase
            .rpc("pro_add_walkin", params: P(p_session: session, p_date: classDate, p_child: child,
                                             p_child_first: clean(first), p_child_last: clean(last),
                                             p_parent_name: clean(parent), p_parent_phone: clean(phone), p_note: clean(note)))
            .execute()
    }

    /// Came / No-show on a juniors class: a session child by signup and date,
    /// or an approved drop-in by its id. Today's class once started only.
    static func setJuniorNoShow(_ child: ProJuniorChild, classDate: String, noShow: Bool) async throws {
        struct P: Encodable {
            let p_signup: UUID?
            let p_dropin: UUID?
            let p_date: String
            let p_no_show: Bool
            enum CodingKeys: String, CodingKey { case p_signup, p_dropin, p_date, p_no_show }
            // Explicit nulls: PostgREST picks the function by argument names.
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                if let v = p_signup { try c.encode(v, forKey: .p_signup) } else { try c.encodeNil(forKey: .p_signup) }
                if let v = p_dropin { try c.encode(v, forKey: .p_dropin) } else { try c.encodeNil(forKey: .p_dropin) }
                try c.encode(p_date, forKey: .p_date)
                try c.encode(p_no_show, forKey: .p_no_show)
            }
        }
        let session = child.kind == .session
        try await supabase
            .rpc("pro_set_junior_no_show",
                 params: P(p_signup: session ? child.id : nil, p_dropin: session ? nil : child.id,
                           p_date: classDate, p_no_show: noShow))
            .execute()
    }

    /// Court 1 to 5, or none, on a You're In! row of one of the week's
    /// clinics. Returns nothing, like the two marks below.
    static func assignCourt(registration: UUID, court: Int?) async throws {
        struct P: Encodable {
            let p_registration: UUID
            let p_court: Int?
            enum CodingKeys: String, CodingKey { case p_registration, p_court }
            // An explicit null for "No court" (AdminRepository.AssignCourtParams).
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(p_registration, forKey: .p_registration)
                if let n = p_court { try c.encode(n, forKey: .p_court) } else { try c.encodeNil(forKey: .p_court) }
            }
        }
        try await supabase
            .rpc("pro_assign_court", params: P(p_registration: registration, p_court: court))
            .execute()
    }

    /// Came / No-show on a registration in one of today's clinics.
    static func setNoShow(registration: UUID, noShow: Bool) async throws {
        struct P: Encodable { let p_registration: UUID; let p_no_show: Bool }
        try await supabase
            .rpc("pro_set_no_show", params: P(p_registration: registration, p_no_show: noShow))
            .execute()
    }

    /// A late cancellation, with an optional note that only Tara reads.
    static func markLateCancel(registration: UUID, note: String?) async throws {
        struct P: Encodable {
            let p_registration: UUID
            let p_note: String?
            enum CodingKeys: String, CodingKey { case p_registration, p_note }
            // An explicit null, never an omitted key: PostgREST picks the
            // function by argument names (AdminRepository.AssignCourtParams).
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(p_registration, forKey: .p_registration)
                if let n = p_note { try c.encode(n, forKey: .p_note) } else { try c.encodeNil(forKey: .p_note) }
            }
        }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        try await supabase
            .rpc("pro_mark_late_cancel",
                 params: P(p_registration: registration, p_note: (trimmed?.isEmpty ?? true) ? nil : trimmed))
            .execute()
    }
}
