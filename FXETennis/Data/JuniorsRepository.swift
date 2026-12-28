//
//  JuniorsRepository.swift
//  FXETennis
//
//  Juniors phase 1 (decision 0061). Every call is a security-definer RPC that
//  reads the account from auth.uid(); no table is read directly (the three
//  juniors tables grant nothing to a client). Children never come from
//  `players`: the server keeps that view adults-only for the apps already on
//  phones (decision 0057).
//
//  Phase 2 for parents (decision 0063): a child's sessions, Register for
//  Session, Request Drop-In, Cancel a drop-in, Can't Attend, and the family's
//  bookings. None of these reads carries a cap, a count or another family's
//  child (hard rule 1); the writes return rows the screens do not need, so
//  each screen reloads instead.
//

import Foundation
import Supabase

enum JuniorsRepository {
    /// The caller's active children, with age and waiver status.
    static func myChildren() async throws -> [Child] {
        try await supabase.rpc("my_children").execute().value
    }

    /// Adds a child. Refuses child_exists, name_required, invalid_birthday,
    /// too_many_children.
    static func addChild(firstName: String, lastName: String, dateOfBirth: String) async throws {
        struct P: Encodable { let p_first_name: String; let p_last_name: String; let p_date_of_birth: String }
        _ = try await supabase
            .rpc("add_my_child", params: P(p_first_name: firstName, p_last_name: lastName, p_date_of_birth: dateOfBirth))
            .execute()
    }

    /// Edits the caller's own child. Refuses not_your_child, child_locked
    /// (approved, declined or signed: only Tara may change name or birthday),
    /// and the same field refusals as adding.
    static func updateChild(id: UUID, firstName: String, lastName: String, dateOfBirth: String) async throws {
        struct P: Encodable { let p_child: UUID; let p_first_name: String; let p_last_name: String; let p_date_of_birth: String }
        _ = try await supabase
            .rpc("update_my_child", params: P(p_child: id, p_first_name: firstName, p_last_name: lastName, p_date_of_birth: dateOfBirth))
            .execute()
    }

    /// Archives the child. Refuses child_has_upcoming while a spot or a late
    /// request is still to come.
    static func removeChild(id: UUID) async throws {
        struct P: Encodable { let p_child: UUID }
        _ = try await supabase.rpc("remove_my_child", params: P(p_child: id)).execute()
    }

    /// The current parent/guardian text, or nil while none is published.
    static func currentWaiver() async throws -> Waiver? {
        let rows: [Waiver] = try await supabase.rpc("current_junior_waiver").execute().value
        return rows.first
    }

    /// The parent signs for one child: version, the parent's typed legal
    /// name, the build. Email and time are recorded by the server.
    static func acceptWaiver(child: UUID, version: String, legalName: String, appVersion: String) async throws {
        struct P: Encodable { let p_child: UUID; let p_version: String; let p_legal_name: String; let p_app_version: String }
        _ = try await supabase
            .rpc("accept_child_waiver", params: P(p_child: child, p_version: version, p_legal_name: legalName, p_app_version: appVersion))
            .execute()
    }

    /// Tara's active programs, in her order.
    static func programs() async throws -> [JuniorProgram] {
        try await supabase.rpc("list_junior_programs").execute().value
    }

    /// The programs one child sees: inside the program's ages, or already in
    /// it (decision 0065, junior_programs_for_child). Refuses not_your_child.
    static func programs(child: UUID) async throws -> [JuniorProgram] {
        struct P: Encodable { let p_child: UUID }
        return try await supabase.rpc("junior_programs_for_child", params: P(p_child: child)).execute().value
    }

    /// Every approval row for the caller's children.
    static func myApprovals() async throws -> [ProgramApproval] {
        try await supabase.rpc("my_program_approvals").execute().value
    }

    /// Asks Tara to approve this child for a program that needs it. A second
    /// tap changes nothing. Refuses approval_declined, approval_not_needed.
    static func requestApproval(child: UUID, program: UUID, note: String? = nil) async throws {
        // The note rides only when there is one (decision 0066): a server
        // before 20261207000002 knows the two-argument call alone.
        if let note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            struct P: Encodable { let p_child: UUID; let p_program: UUID; let p_note: String }
            _ = try await supabase.rpc("request_program_approval", params: P(p_child: child, p_program: program, p_note: note)).execute()
        } else {
            struct P: Encodable { let p_child: UUID; let p_program: UUID }
            _ = try await supabase.rpc("request_program_approval", params: P(p_child: child, p_program: program)).execute()
        }
    }

    // MARK: - phase 2: sessions and drop-ins (20261203000002 to 000004)

    /// The published sessions open to this child: dates, times, this child's
    /// prices and opening, and this child's own sign-up. Refuses
    /// not_your_child.
    static func sessions(child: UUID) async throws -> [JuniorSession] {
        struct P: Encodable { let p_child: UUID }
        return try await supabase.rpc("junior_sessions_for_child", params: P(p_child: child)).execute().value
    }

    /// This child's juniors clinics, such as Elite days (launch checklist
    /// J8): published ones within the child's ages or already theirs, with
    /// the child's price, opening and own registration. Refuses
    /// not_your_child.
    static func clinics(child: UUID) async throws -> [JuniorClinic] {
        struct P: Encodable { let p_child: UUID }
        return try await supabase.rpc("junior_clinics_for_child", params: P(p_child: child)).execute().value
    }

    /// Every sign-up and drop-in of the caller's own children.
    static func myBookings() async throws -> [JuniorBooking] {
        try await supabase.rpc("my_junior_bookings").execute().value
    }

    /// Register for Session. Refuses junior_waiver_required,
    /// junior_waiver_not_available, card_required, card_declined,
    /// session_not_found, session_canceled, dropin_only,
    /// program_approval_required, registration_not_open, session_over,
    /// already_signed_up, session_full.
    static func signUp(session: UUID, child: UUID) async throws {
        struct P: Encodable { let p_session: UUID; let p_child: UUID }
        _ = try await supabase.rpc("junior_sign_up", params: P(p_session: session, p_child: child)).execute()
    }

    /// Takes back a sign-up Tara has not answered (decision 0073). Refuses
    /// not_your_child, signup_not_open.
    static func cancelSignup(_ id: UUID) async throws {
        struct P: Encodable { let p_signup: UUID }
        _ = try await supabase.rpc("junior_cancel_signup", params: P(p_signup: id)).execute()
    }

    /// Request Drop-In for one or more class dates ("yyyy-MM-dd"), all or
    /// none. Refuses the waiver and card refusals, session_not_found,
    /// session_canceled, already_signed_up, not_a_class_date, class_started,
    /// dropin_declined. A date already asked for changes nothing.
    static func requestDropins(session: UUID, child: UUID, dates: [String]) async throws {
        struct P: Encodable { let p_session: UUID; let p_child: UUID; let p_dates: [String] }
        _ = try await supabase
            .rpc("junior_request_dropins", params: P(p_session: session, p_child: child, p_dates: dates))
            .execute()
    }

    /// The number parents text Tara at (Text Tara for Faster Approval), digits
    /// only, or nil until she sets one on her laptop (20261211000003).
    static func taraTextPhone() async throws -> String? {
        try await supabase.rpc("tara_text_phone").execute().value
    }

    /// Cancels one drop-in, asked for or approved, before the class starts.
    /// Refuses not_your_child, class_started, dropin_not_open.
    static func cancelDropin(_ id: UUID) async throws {
        struct P: Encodable { let p_dropin: UUID }
        _ = try await supabase.rpc("junior_cancel_dropin", params: P(p_dropin: id)).execute()
    }

    /// Can't Attend for one class date of a sign-up: for Tara's information,
    /// no refund. Refuses not_your_child, not_signed_up, not_a_class_date,
    /// class_started.
    static func cantAttend(signup: UUID, date: String) async throws {
        struct P: Encodable { let p_signup: UUID; let p_date: String }
        _ = try await supabase.rpc("junior_cant_attend", params: P(p_signup: signup, p_date: date)).execute()
    }
}
