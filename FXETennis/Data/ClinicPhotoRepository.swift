//
//  ClinicPhotoRepository.swift
//  FXETennis
//
//  The message board's pictures (20261202000001): a private bucket. Tara's go
//  in through the clinic-photo-upload function, which removes the place a
//  photo was taken; everyone else only downloads the ones on a message they
//  can see. Never a signed URL, a listing or an info call: the policy refuses
//  a player all three.
//

import Foundation
import Supabase

enum ClinicPhotoRepository {

    /// Stores one JPEG for this clinic and returns its name in the bucket.
    static func upload(_ jpeg: Data, clinic: UUID, to server: SupabaseClient = supabase) async throws -> String {
        struct Stored: Decodable { let path: String }
        let stored: Stored = try await server.functions.invoke("clinic-photo-upload", options: .init(
            method: .post, query: [URLQueryItem(name: "clinic_id", value: clinic.uuidString.lowercased())],
            headers: ["Content-Type": "image/jpeg"], body: jpeg))
        return stored.path
    }

    /// One picture's bytes, from this phone's memory when the same person has
    /// opened it before.
    static func photo(_ path: String, from server: SupabaseClient = supabase, over session: URLSession = .keepsNothing,
                      user: UUID? = SnapshotStore.currentUserId,
                      token: @escaping @Sendable () async throws -> String = { try await supabase.auth.session.accessToken }) async throws -> Data {
        // By person: the next one to sign in on this phone never sees it.
        let key = "\(user?.uuidString ?? "")/\(path)" as NSString
        if let data = memory.object(forKey: key) { return data as Data }

        // The library's own download, but with our request for two reasons.
        // Its session keeps answers on disk, past a sign-out. And when a login
        // cannot be renewed on bad signal it asks as nobody, which the server
        // answers "not found": that would read as "Photo removed".
        let storage = server.storage.configuration
        let signedIn: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
            var request = request
            request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
            return try await session.data(for: request)
        }
        let bucket = SupabaseStorageClient(configuration: .init(
            url: storage.url, headers: storage.headers,
            session: .init(fetch: signedIn, upload: { request, _ in try await signedIn(request) }))).from("clinic-photos")
        let data = try await bucket.download(path: path)
        memory.setObject(data as NSData, forKey: key, cost: data.count)
        return data
    }

    /// Gone from the bucket: 90 days after the clinic, or Tara removed it.
    static func isRemoved(_ error: Error) -> Bool {
        (error as? StorageError)?.statusCode == "404"
    }

    /// At sign-out, with everything else this phone holds of that person.
    static func forgetAll() { memory.removeAllObjects() }

    /// About twenty pictures; iOS empties it when memory is short.
    private static let memory: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 20_000_000
        return cache
    }()
}

extension URLSession {
    /// Keeps no answer, on disk or in memory.
    static let keepsNothing: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        return URLSession(configuration: settings)
    }()
}
