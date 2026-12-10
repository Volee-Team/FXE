//
//  JuniorClinics.swift
//  FXETennis
//
//  A child's juniors clinics, such as Elite days (decision 0063 §5, launch
//  checklist J8): a clinic tied to a program, registered like an adult
//  clinic with the child as the player. Read from junior_clinics_for_child,
//  which gives this child's price, opening and own registration, never a
//  cap, a count or another child (hard rule 1). The members' site's
//  juniorClinicCard in web/play/play.js, decision for decision.
//

import Foundation

struct JuniorClinic: Decodable, Identifiable, Equatable, Sendable {
    let clinicId: UUID
    let name: String
    let programId: UUID
    let programName: String
    let description: String?
    let startsAt: Date
    let endsAt: Date
    let durationMinutes: Int?
    let clinicStatus: String
    let priceCents: Int?
    let opensAt: Date?
    let closesAt: Date?
    let needsApproval: Bool
    let approvalStatus: String?
    let registrationId: UUID?
    let registrationStatus: RegistrationStatus?

    var id: UUID { clinicId }
    var isCanceled: Bool { clinicStatus == "canceled" }

    enum CodingKeys: String, CodingKey {
        case name, description
        case clinicId = "clinic_id"
        case programId = "program_id"
        case programName = "program_name"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case durationMinutes = "duration_minutes"
        case clinicStatus = "clinic_status"
        case priceCents = "price_cents"
        case opensAt = "opens_at"
        case closesAt = "closes_at"
        case needsApproval = "needs_approval"
        case approvalStatus = "approval_status"
        case registrationId = "registration_id"
        case registrationStatus = "registration_status"
    }

    /// The moments are read as JuniorSession reads them (JuniorClock.moment),
    /// so a test decodes exactly what the server sends with a plain decoder.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func moment(_ key: CodingKeys) throws -> Date {
            guard let d = JuniorClock.moment(try c.decodeIfPresent(String.self, forKey: key)) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "not a timestamp")
            }
            return d
        }
        clinicId = try c.decode(UUID.self, forKey: .clinicId)
        name = try c.decode(String.self, forKey: .name)
        programId = try c.decode(UUID.self, forKey: .programId)
        programName = try c.decodeIfPresent(String.self, forKey: .programName) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description)
        startsAt = try moment(.startsAt)
        endsAt = try moment(.endsAt)
        durationMinutes = try c.decodeIfPresent(Int.self, forKey: .durationMinutes)
        clinicStatus = try c.decodeIfPresent(String.self, forKey: .clinicStatus) ?? "published"
        priceCents = try c.decodeIfPresent(Int.self, forKey: .priceCents)
        opensAt = JuniorClock.moment(try c.decodeIfPresent(String.self, forKey: .opensAt))
        closesAt = JuniorClock.moment(try c.decodeIfPresent(String.self, forKey: .closesAt))
        needsApproval = try c.decodeIfPresent(Bool.self, forKey: .needsApproval) ?? false
        approvalStatus = try c.decodeIfPresent(String.self, forKey: .approvalStatus)
        registrationId = try c.decodeIfPresent(UUID.self, forKey: .registrationId)
        registrationStatus = try c.decodeIfPresent(RegistrationStatus.self, forKey: .registrationStatus)
    }
}

/// The one thing a parent can do on a juniors clinic card.
enum JuniorClinicAction: Equatable {
    case none, cancel, leaveWaitlist, respond, askApproval, opens(Date), closed, register
}

enum JuniorClinicPlan {
    /// As the site: a canceled or started clinic offers nothing; a live
    /// registration its own action; then approval, opening, closing, Register.
    static func action(_ c: JuniorClinic, now: Date) -> JuniorClinicAction {
        if c.isCanceled || now >= c.startsAt { return .none }
        switch c.registrationStatus {
        case .in_?: return .cancel
        case .pool?: return .leaveWaitlist
        case .responseNeeded?: return .respond
        case .canceled?, nil: break
        }
        if c.needsApproval && c.approvalStatus != "approved" { return .askApproval }
        if let opens = c.opensAt, now < opens { return .opens(opens) }
        if let closes = c.closesAt, now >= closes { return .closed }
        return .register
    }

    /// The chip: the clinic's Canceled, else a live registration's status.
    static func chip(_ c: JuniorClinic) -> RegistrationStatus? {
        if c.isCanceled { return .canceled }
        if let s = c.registrationStatus, s != .canceled { return s }
        return nil
    }

    /// Inside the cutoff the full fee applies (decision 0013), and the
    /// parent is told before the cancel, as on an adult clinic.
    static func isLateCancel(_ c: JuniorClinic, cutoffHours: Int, now: Date) -> Bool {
        c.startsAt.timeIntervalSince(now) < Double(cutoffHours) * 3600
    }

    /// A juniors refusal in the juniors words (waiver, card, approval, ages);
    /// anything else as an adult clinic's.
    static func outcome(for error: Error) -> JuniorSessionPlan.Outcome {
        let m = String(describing: error)
        if ["card_", "junior_waiver", "program_approval_required", "age_out_of_range"].contains(where: { m.contains($0) }) {
            return JuniorSessionPlan.outcome(for: error)
        }
        let adult = ClinicDetailModel.outcome(for: error)
        return JuniorSessionPlan.Outcome(notice: adult.notice, reopens: nil)
    }
}

/// The words on a juniors clinic card, the members' site's.
enum JuniorClinicWords {
    private static func format(_ pattern: String, _ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = JuniorClock.zone
        f.dateFormat = pattern
        return f.string(from: date)
    }

    /// "Monday, December 14".
    static func dayLine(_ c: JuniorClinic) -> String { format("EEEE, MMMM d", c.startsAt) }

    /// "4:00 PM – 5:30 PM".
    static func timesLine(_ c: JuniorClinic) -> String {
        format("h:mm a", c.startsAt) + " – " + format("h:mm a", c.endsAt)
    }

    /// "90 min, $25".
    static func priceLine(_ c: JuniorClinic) -> String? {
        guard let cents = c.priceCents else { return nil }
        let length = c.durationMinutes.map { "\($0) min" } ?? "Clinic"
        return "\(length), \(cents.centsAsPrice)"
    }

    static let lateCancelLine = "This cancellation is within 3 hours of clinic and the full clinic fee will apply."
}
