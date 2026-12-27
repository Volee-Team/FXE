//
//  AdminReadsTests.swift
//  FXETennisTests
//
//  What Tara's two bounded reads and a player's Past ask the server for, against a server that
//  answers from this file: nothing goes over the network.
//

import Supabase
import XCTest
@testable import FXETennis

final class AdminReadsTests: XCTestCase {

    private final class StubServer: URLProtocol {
        nonisolated(unsafe) static var answer: (URLComponents) -> (Data, [String: String]) = { _ in (Data("[]".utf8), [:]) }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let url = request.url!
            let (body, headers) = Self.answer(URLComponents(url: url, resolvingAgainstBaseURL: false)!)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private var server: SupabaseClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubServer.self]
        return SupabaseClient(supabaseURL: URL(string: "http://stub.test")!, supabaseKey: "test",
                              options: .init(global: .init(session: URLSession(configuration: config))))
    }

    private func value(_ name: String, in url: URLComponents) -> String? {
        url.queryItems?.first { $0.name == name }?.value
    }

    /// Past shows the last seven days; the read goes back eight, so none of
    /// them is cut off. 2027-01-15 08:00 UTC less eight days, by hand.
    func testManageReadsEightDaysBack() async throws {
        nonisolated(unsafe) var floor: String?
        StubServer.answer = { url in
            floor = self.value("ends_at", in: url)
            return (Data("[]".utf8), [:])
        }
        _ = try await AdminRepository.currentClinics(now: Date(timeIntervalSince1970: 1_800_000_000), from: server)
        XCTAssertEqual(floor?.hasPrefix("gte.2027-01-07T08:00:00"), true, floor ?? "no floor")
    }

    /// The server stops at 1,000 rows a read, so the rest are asked for.
    func testEveryRowIsCountedPastAThousand() async throws {
        let clinic = UUID(), total = 2_345
        nonisolated(unsafe) var starts: [Int] = []
        StubServer.answer = { url in
            let start = Int(self.value("offset", in: url) ?? "") ?? 0
            let count = min(1_000, total - start)
            starts.append(start)
            let row = #"{"clinic_id":"\#(clinic)","status":"in","paid":false}"#
            let body = "[" + Array(repeating: row, count: max(count, 0)).joined(separator: ",") + "]"
            return (Data(body.utf8), ["Content-Range": "\(start)-\(start + count - 1)/\(total)"])
        }
        let rows = try await AdminRepository.rosterRows(clinics: [clinic], from: server)
        XCTAssertEqual(rows.count, total)
        XCTAssertEqual(starts, [0, 1_000, 2_000])
    }

    /// Past stopped at 40 when a player already had 52 (2026-12-26).
    func testPastBringsEveryClinicPlayed() async throws {
        StubServer.answer = { url in
            let asked = Int(self.value("limit", in: url) ?? "") ?? 1_000
            let rows = (0..<min(asked, 52)).map { _ in
                #"{"registration_id":"\#(UUID())","clinic_id":"\#(UUID())","name":"Ladies","starts_at":"2026-12-01T14:00:00Z","ends_at":"2026-12-01T15:00:00Z","duration_minutes":60,"category":null,"status":"in","no_show":false,"late_cancel":false,"price_cents_charged":1800,"paid":true}"#
            }
            return (Data("[\(rows.joined(separator: ","))]".utf8), [:])
        }
        let past = try await RegistrationRepository.past(from: server)
        XCTAssertEqual(past.count, 52)
    }
}
