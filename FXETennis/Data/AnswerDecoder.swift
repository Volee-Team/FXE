//
//  AnswerDecoder.swift
//  FXETennis
//
//  Every answer from the database is read here. One this version cannot read
//  (a renamed field, a status added later) still fails the screen as before,
//  and is also reported once per launch with the crash reports: until
//  2026-12-28 the phone said "Couldn't load" and nobody was told.
//
//  WHAT IS SENT: what was being read, and the field where reading stopped.
//  Never the answer, and never Swift's own description of the error, which can
//  quote a value from it.
//

import Foundation
import Supabase

final class AnswerDecoder: JSONDecoder, @unchecked Sendable {
    private let report: @Sendable (AnyJSON) -> Void
    private let lock = NSLock()
    private var told: Set<AnyJSON> = []

    /// Reads as the library's own decoder does (its dates, its keys).
    init(like base: JSONDecoder = PostgrestClient.Configuration.jsonDecoder,
         report: @escaping @Sendable (AnyJSON) -> Void) {
        self.report = report
        super.init()
        dateDecodingStrategy = base.dateDecodingStrategy
        dataDecodingStrategy = base.dataDecodingStrategy
        keyDecodingStrategy = base.keyDecodingStrategy
        nonConformingFloatDecodingStrategy = base.nonConformingFloatDecodingStrategy
    }

    override func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try super.decode(type, from: data) } catch let error as DecodingError {
            // The library tries every refusal as a PostgrestError first; one that
            // is not (a proxy's page) is its business, not an answer of ours.
            if type != PostgrestError.self {
                let place = Self.place(type, error)
                if lock.withLock({ told.insert(place).inserted }) { report(place) }
            }
            throw error
        }
    }

    static func place(_ type: Any.Type, _ error: DecodingError) -> AnyJSON {
        let (problem, context, missing): (String, DecodingError.Context?, CodingKey?) = switch error {
        case let .typeMismatch(_, context): ("typeMismatch", context, nil)
        case let .valueNotFound(_, context): ("valueNotFound", context, nil)
        case let .keyNotFound(key, context): ("keyNotFound", context, key)
        case let .dataCorrupted(context): ("dataCorrupted", context, nil)
        @unknown default: ("other", nil, nil)
        }
        // "[]" for any row, so the same fault in row 3 and row 7 is one report.
        let path = ((context?.codingPath ?? []) + [missing].compactMap { $0 })
            .map { $0.intValue == nil ? $0.stringValue : "[]" }.joined(separator: ".")
        return .object(["reading": .string(String(describing: type)), "problem": .string(problem), "at": .string(path)])
    }

    static let reporting = AnswerDecoder { place in
        let report = DiagnosticReport.here(kind: .unreadable, payload: place)
        Task.detached(priority: .background) { await DiagnosticsOutbox.shared.enqueue([report]) }
    }
}
