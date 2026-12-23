//
//  EndedLogin.swift
//  FXETennis
//
//  Which login this phone was last asked to end. Signing out can take seconds
//  on bad signal, and the app can be closed in the middle of it; the mark is
//  what lets the next launch finish the job instead of opening as the person
//  who left. It names one login (the token's own session id, which a refresh
//  keeps and every new sign-in replaces), so it can never touch whoever signs
//  in afterwards, the same person included.
//

import Foundation
import Supabase

enum EndedLogin {
    private static let key = "fxe.signout.login"

    static func mark(_ login: Session?) {
        guard let id = login.flatMap({ sessionId(in: $0.accessToken) }) else { return }
        UserDefaults.standard.set(id, forKey: key)
    }

    static func matches(_ login: Session?) -> Bool {
        guard let id = login.flatMap({ sessionId(in: $0.accessToken) }) else { return false }
        return id == UserDefaults.standard.string(forKey: key)
    }

    /// The `session_id` claim of a Supabase access token.
    static func sessionId(in accessToken: String) -> String? {
        struct Claims: Decodable { let session_id: String? }
        let parts = accessToken.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var body = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while body.count % 4 != 0 { body += "=" }
        return Data(base64Encoded: body).flatMap { try? JSONDecoder().decode(Claims.self, from: $0) }?.session_id
    }
}

/// Where supabase-swift keeps the login: its own Keychain storage, with one
/// rule on top. A token refresh cannot be stopped, and one that answers after
/// a sign-out would store the login again, over whoever signed in meanwhile.
/// A login being ended may still be renewed, never put back.
struct LoginStorage: AuthLocalStorage {
    var base: any AuthLocalStorage = AuthClient.Configuration.defaultLocalStorage

    func store(key: String, value: Data) throws {
        if EndedLogin.matches(login(value)), !EndedLogin.matches(login(try? base.retrieve(key: key))) { return }
        try base.store(key: key, value: value)
    }

    func retrieve(key: String) throws -> Data? { try base.retrieve(key: key) }
    func remove(key: String) throws { try base.remove(key: key) }

    private func login(_ data: Data?) -> Session? {
        data.flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
    }
}
