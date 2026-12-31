//
//  AnswerDecoder.swift
//  FXETennis
//
//  Every answer from the database is read here. One this version cannot read
//  (a renamed field, a status added later) still fails the screen as before,
//  and is also reported, once per build, with the crash reports: until
//  2026-12-28 the phone said "Couldn't load" and nobody was told.
//
//  WHAT IS SENT: what was being read (the Swift type's name, so two reads do not
//  share one), and the field where reading stopped.
//  Never the answer, and never Swift's own description of the error, which can
//  quote a value from it.
//

import Foundation
import Supabase

final class AnswerDecoder: JSONDecoder, @unchecked Sendable {
    private let report: @Sendable (AnyJSON) -> Void
    private let lock = NSLock()
    /// What was reported already, kept between launches: twenty reports a day
    /// is all the server takes from one account, and a crash comes first.
    private let store: UserDefaults
    private static let key = "answersNotRead"

    /// Reads as the library's own decoder does (its dates, its keys).
    init(like base: JSONDecoder = PostgrestClient.Configuration.jsonDecoder, store: UserDefaults = .standard,
         report: @escaping @Sendable (AnyJSON) -> Void) {
        self.report = report
        self.store = store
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
                if isNew(place) { report(place) }
            }
            throw error
        }
    }

    private func isNew(_ place: AnyJSON) -> Bool {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        guard let words = place.objectValue?.sorted(by: { $0.key < $1.key }).compactMap(\.value.stringValue) else { return false }
        let line = ([build] + words).joined(separator: "|")
        return lock.withLock {
            // Another build's lines go: a new version may meet the same fault again.
            var told = (store.stringArray(forKey: Self.key) ?? []).filter { $0.hasPrefix(build + "|") }
            guard !told.contains(line), told.count < Self.most else { return false }
            told.append(line)
            store.set(told, forKey: Self.key)
            return true
        }
    }

    /// Reports one build ever sends from one phone.
    static let most = 8

    static func place(_ type: Any.Type, _ error: DecodingError) -> AnyJSON {
        let (problem, context, missing): (String, DecodingError.Context?, CodingKey?) = switch error {
        case let .typeMismatch(_, context): ("typeMismatch", context, nil)
        case let .valueNotFound(_, context): ("valueNotFound", context, nil)
        case let .keyNotFound(key, context): ("keyNotFound", context, key)
        case let .dataCorrupted(context): ("dataCorrupted", context, nil)
        @unknown default: ("other", nil, nil)
        }
        let path = ((context?.codingPath ?? []) + [missing].compactMap { $0 })
            .map(word).joined(separator: ".")
        return .object(["reading": .string(String(describing: type)), "problem": .string(problem), "at": .string(path)])
    }

    /// A field's name, only when the name is written in the app: a plain enum
    /// case, which is what every CodingKeys is. "[]" for any row, so the same
    /// fault in row 3 and row 7 is one report. Any other key may come from the
    /// answer and is "{}". It allows what we know, because Apple's own key types
    /// change: iOS 26 names a dictionary's key differently from iOS 27.
    private static func word(_ key: CodingKey) -> String {
        if key.intValue != nil { return "[]" }
        let mirror = Mirror(reflecting: key)
        return mirror.displayStyle == .enum && mirror.children.isEmpty ? key.stringValue : "{}"
    }

    static func file(_ place: AnyJSON, in outbox: DiagnosticsOutbox) async {
        await outbox.enqueue([DiagnosticReport.here(kind: .unreadable, payload: place)])
    }

    static let reporting = AnswerDecoder { place in
        Task.detached(priority: .background) { await file(place, in: .shared) }
    }
}
