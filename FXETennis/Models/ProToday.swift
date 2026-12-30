//
//  ProToday.swift
//  FXETennis
//
//  What a pro sees on the Today tab (decision 0025), and the pure rules the
//  screen applies to it, kept apart from the network so they are unit-tested
//  (ProTodayTests).
//
//  Tara, 2026-09-28: "Let the pros see who is coming to the clinics that day.
//  I don't want the pros to invite people from the player pool. See anything
//  financial at all." So the row below is the whole contract, from
//  pro_week()'s columns: no price, no paid flag, no charge, no
//  note, no phone or email, no Player Pool. The database decides what a pro
//  may read; this type only decodes it.
//

import Foundation

/// One row of pro_week(): one You're In! registration, or, for a clinic
/// nobody is in yet, the clinic alone with every registration field nil.
struct ProTodayRow: Decodable, Sendable, Equatable {
    let clinicId: UUID
    let clinicName: String
    let startsAt: Date
    let endsAt: Date
    let registrationId: UUID?
    let firstName: String?
    let lastName: String?
    let courtNumber: Int?
    let noShow: Bool?
    /// The adult's NTRP rating (decision 0066, Tara 2026-12-07: "allow pros
    /// to see usta ratings on everyone"); nil when unrated, or from a server
    /// before 20261207000002.
    var adultRating: Double? = nil
    /// Member or not, as Tara has it now (20261210000004; Tara 2026-12-10:
    /// "Pros should see if players are members or nonmembers (along with
    /// rating)"); nil from a server before it.
    var isMember: Bool? = nil
    /// 'adult' or 'junior', the clinic's; nil from a server before pro_week
    /// sent it. Only Tara late-cancels a child.
    var kind: String? = nil

    enum CodingKeys: String, CodingKey {
        case clinicId = "clinic_id"
        case clinicName = "clinic_name"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case registrationId = "registration_id"
        case firstName = "first_name"
        case lastName = "last_name"
        case courtNumber = "court_number"
        case noShow = "no_show"
        case adultRating = "adult_rating"
        case isMember = "is_member"
        case kind
    }
}

/// A player on a pro's list: someone You're In! for one of today's clinics.
struct ProTodayPlayer: Identifiable, Sendable, Equatable {
    /// The registration's id: what the two pro actions act on.
    let id: UUID
    let firstName: String
    let lastName: String
    let court: Int?
    let noShow: Bool
    var rating: Double? = nil
    var isMember: Bool? = nil

    var name: String { "\(firstName) \(lastName)" }
}

/// One New York day of a pro's week and its clinics, earliest first.
struct ProDay: Identifiable, Sendable, Equatable {
    /// Midnight in New York.
    let id: Date
    let title: String
    let isToday: Bool
    var clinics: [ProTodayClinic]
    /// The day's juniors classes (pro_junior_week, decision 0068).
    var juniors: [ProJuniorClass] = []
}

/// One of the week's clinics and who is coming.
struct ProTodayClinic: Identifiable, Sendable, Equatable {
    let id: UUID
    let name: String
    let startsAt: Date
    let endsAt: Date
    var players: [ProTodayPlayer]
    var isJunior = false
}

enum ProToday {

    /// The flat rows as clinics, earliest first, each with its players in
    /// court order (no court last, then by last and first name): the same
    /// order as Tara's court sheet on her roster. The server sorts too; this
    /// does not rely on it.
    static func group(_ rows: [ProTodayRow]) -> [ProTodayClinic] {
        var clinics: [UUID: ProTodayClinic] = [:]
        for row in rows {
            var clinic = clinics[row.clinicId]
                ?? ProTodayClinic(id: row.clinicId, name: row.clinicName, startsAt: row.startsAt, endsAt: row.endsAt, players: [],
                                  isJunior: row.kind == "junior")
            if let id = row.registrationId, !clinic.players.contains(where: { $0.id == id }) {
                clinic.players.append(ProTodayPlayer(
                    id: id,
                    firstName: row.firstName ?? "",
                    lastName: row.lastName ?? "",
                    court: row.courtNumber,
                    noShow: row.noShow ?? false,
                    rating: row.adultRating,
                    isMember: row.isMember))
            }
            clinics[row.clinicId] = clinic
        }
        return clinics.values
            .map { clinic in
                var c = clinic
                c.players.sort(by: courtOrder)
                return c
            }
            .sorted { ($0.startsAt, $0.id.uuidString) < ($1.startsAt, $1.id.uuidString) }
    }

    /// Court 1 to 5 first, then nobody's court; within each, last name, then
    /// first name.
    static func courtOrder(_ a: ProTodayPlayer, _ b: ProTodayPlayer) -> Bool {
        let courtA = a.court ?? Int.max, courtB = b.court ?? Int.max
        if courtA != courtB { return courtA < courtB }
        if a.lastName != b.lastName { return a.lastName < b.lastName }
        return a.firstName < b.firstName
    }

    /// The week (pro_week, 20261107000002) as New York days, today first.
    /// Tara, 2026-11-06: "Allow pros to have access to the week ahead and what
    /// players are signed up. Not just day of".
    /// A day with only juniors classes is a day too.
    static func days(_ rows: [ProTodayRow], juniors: [ProJuniorRow] = [], now: Date = .now) -> [ProDay] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ServiceWeek.timeZone
        let today = calendar.startOfDay(for: now)
        var days: [Date: [ProTodayClinic]] = [:]
        var classes: [Date: [ProJuniorClass]] = [:]
        for clinic in group(rows) {
            days[calendar.startOfDay(for: clinic.startsAt), default: []].append(clinic)
        }
        for c in ProJuniors.classes(juniors) {
            classes[calendar.startOfDay(for: c.startsAt), default: []].append(c)
        }
        return Set(days.keys).union(classes.keys).sorted().map { day in
            ProDay(id: day, title: dayTitle(day, today: today, calendar: calendar),
                   isToday: day == today, clinics: days[day] ?? [], juniors: classes[day] ?? [])
        }
    }

    /// "Today", "Tomorrow", else "Sunday, Nov 8", on New York's calendar.
    static func dayTitle(_ day: Date, today: Date, calendar: Calendar) -> String {
        let ahead = calendar.dateComponents([.day], from: today, to: day).day ?? 0
        if ahead == 0 { return "Today" }
        if ahead == 1 { return "Tomorrow" }
        var style = Date.FormatStyle().weekday(.wide).month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return day.formatted(style)
    }

    /// Late cancel is offered where the server would accept it: inside the
    /// cutoff or after the start (registration_mark_late_cancel). Before the
    /// cutoff a cancellation is free, and it is the player's to make. Never
    /// for a child: the server leaves that to Tara.
    static func canLateCancel(_ clinic: ProTodayClinic, cutoffHours: Int, now: Date = Date()) -> Bool {
        !clinic.isJunior && CancelPolicy.isInsideCutoff(startsAt: clinic.startsAt, cutoffHours: cutoffHours, now: now)
    }

    /// Came / No-show means something once the clinic has started.
    static func canMarkNoShow(_ clinic: ProTodayClinic, now: Date = Date()) -> Bool { clinic.startsAt <= now }

    /// Beside the rating on a player's row; nothing from an older server.
    static func memberLine(_ isMember: Bool?) -> String? {
        isMember.map { $0 ? "Member" : "Non-member" }
    }

    static let onlyTara = "Only \(Club.coach) can change this."

    /// The server's refusals to a pro, in words that never mention money.
    /// Once Tara has charged a clinic, every row of it answers a pro
    /// clinic_locked, charged or not (20260928600001), so the answer says
    /// nothing about any one player; charged_refund_first is mapped to the
    /// same words in case it ever reaches a pro, because "Already charged" is
    /// exactly what a pro must not be told.
    static func message(for error: Error) -> String { ServerRefusal.line(for: error, words) }

    private static let words: [String: String] = {
        var words = [
            "clinic_locked": onlyTara, "charged_refund_first": onlyTara,
            // Demoted from pro while the tab was open: the tab goes at the next
            // profile load; until then, say only what is true.
            "not_authorized": onlyTara,
            "not_late_yet": "Not late yet.",
            "clinic_canceled": "That clinic is canceled.",
        ]
        for code in ["registration_not_in", "not_today", "not_this_week", "registration_not_found",
                     // The juniors marks (pro_set_junior_no_show, decision 0068).
                     "signup_not_found", "dropin_not_found", "dropin_not_approved",
                     "session_not_found", "not_a_class_date", "class_not_started"] {
            words[code] = ServerRefusal.changedUnderYou
        }
        return words
    }()
}
