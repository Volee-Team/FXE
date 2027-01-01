//
//  ClinicPhotoTests.swift
//  FXETennisTests
//
//  Photos on the message board. The rules, not the code:
//
//    * What is uploaded is an upright sRGB JPEG, at most 1600 on its long
//      side and under 1 MB, whatever was picked.
//    * A Send that failed is tried again without uploading a photo twice or
//      sending the message twice.
//    * A message without photos asks the server for exactly what it did
//      before there were photos.
//    * "Photo removed" only when the server says the photo is not there.
//    * One person's photos never answer for the next one on this phone.
//

import ImageIO
import Supabase
import UniformTypeIdentifiers
import XCTest
@testable import FXETennis

/// Answers every request from a closure and keeps what was asked.
final class PhotoStub: URLProtocol {
    nonisolated(unsafe) static var answer: (URLRequest) throws -> (Int, Data) = { _ in (200, Data("{}".utf8)) }
    nonisolated(unsafe) static var asked: [(request: URLRequest, body: Data)] = []

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PhotoStub.self]
        return URLSession(configuration: config)
    }
    static func server() -> SupabaseClient {
        asked = []
        return SupabaseClient(supabaseURL: URL(string: "http://stub.test")!, supabaseKey: "anon",
                              options: .init(global: .init(session: session())))
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&chunk, maxLength: chunk.count), n > 0 { body.append(chunk, count: n) }
            stream.close()
        }
        Self.asked.append((request, body))
        do {
            let (status, data) = try Self.answer(request)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                                                  headerFields: ["Content-Type": "application/json"])!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

final class ClinicPhotoTests: XCTestCase {

    // MARK: - making one small

    private typealias Paint = (CGContext, CGSize) -> Void

    private func picture(_ width: Int, _ height: Int, as type: UTType = .jpeg, orientation: Int = 1,
                         space: CFString = CGColorSpace.sRGB, clear: Bool = false, _ paint: Paint) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: space)!,
            bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue))
        paint(context, CGSize(width: width, height: height))
        let out = NSMutableData()
        let file = try XCTUnwrap(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(file))
        return out as Data
    }

    /// Red on the left half, blue on the right.
    private let halves: Paint = { c, size in
        c.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
        c.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); c.fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
    }

    private struct Read { let width: Int, height: Int, type: String?, orientation: Int?; let image: CGImage }
    private func read(_ data: Data) throws -> Read {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return Read(width: image.width, height: image.height, type: CGImageSourceGetType(source) as String?,
                    orientation: about?[kCGImagePropertyOrientation] as? Int, image: image)
    }

    /// The colour at a point, counted from the top left.
    private func colour(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return pixel.prefix(3).map(Int.init)
    }

    func testABigPhotoIsSixteenHundredOnItsLongSide() throws {
        let small = try read(XCTUnwrap(ClinicPhoto.jpeg(from: picture(4000, 3000, halves))))
        XCTAssertEqual([small.width, small.height], [1600, 1200])
        XCTAssertEqual(small.type, "public.jpeg")
    }

    func testASmallPhotoIsNotMadeBigger() throws {
        let small = try read(XCTUnwrap(ClinicPhoto.jpeg(from: picture(640, 480, halves))))
        XCTAssertEqual([small.width, small.height], [640, 480])
    }

    /// Orientation 6 is a phone held upright: shown a quarter turn clockwise,
    /// so what is stored on the left is seen at the top. The server drops the
    /// tag, so the pixels themselves must be turned.
    func testARotatedPhotoComesOutUpright() throws {
        for type in [UTType.jpeg, .heic] {
            let small = try read(XCTUnwrap(ClinicPhoto.jpeg(from: picture(3200, 1600, as: type, orientation: 6, halves))))
            XCTAssertEqual([small.width, small.height], [800, 1600], type.identifier)
            XCTAssertEqual(small.orientation ?? 1, 1, type.identifier)
            let top = colour(small.image, 400, 100), bottom = colour(small.image, 400, 1500)
            XCTAssertGreaterThan(top[0], 200, "\(type.identifier): red on top, got \(top)")
            XCTAssertLessThan(top[2], 60, "\(type.identifier): \(top)")
            XCTAssertGreaterThan(bottom[2], 200, "\(type.identifier): blue below, got \(bottom)")
        }
    }

    /// The server also drops the colour profile, so a phone's wide colours
    /// must already be sRGB; and a clear PNG goes on white, not black.
    func testAWideColourPNGWithClearPartsIsPlainOnWhite() throws {
        let png = try picture(200, 200, as: .png, space: CGColorSpace.displayP3, clear: true) { _, _ in }
        let small = try read(XCTUnwrap(ClinicPhoto.jpeg(from: png)))
        XCTAssertEqual(small.image.colorSpace?.name, CGColorSpace.sRGB)
        XCTAssertTrue(colour(small.image, 100, 100).allSatisfy { $0 > 245 }, "\(colour(small.image, 100, 100))")
    }

    /// Noise is the worst a JPEG can meet: quality alone does not get it there.
    func testTheHeaviestPhotoStillFits() throws {
        var seed = SystemRandomNumberGenerator()
        let noise = try picture(1600, 1600) { c, size in
            let bytes = c.data!.bindMemory(to: UInt64.self, capacity: c.bytesPerRow * Int(size.height) / 8)
            for i in 0..<(c.bytesPerRow * Int(size.height) / 8) { bytes[i] = seed.next() }
        }
        let small = try XCTUnwrap(ClinicPhoto.jpeg(from: noise))
        XCTAssertLessThan(small.count, 1_048_576)
        XCTAssertGreaterThan(try read(small).width, 400, "smaller only as far as it must be")
    }

    func testSomethingThatIsNotAPictureIsNil() {
        XCTAssertNil(ClinicPhoto.jpeg(from: Data("not a picture".utf8)))
    }

    // MARK: - on the wire

    private func keys(_ body: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    func testWithoutPhotosTheRequestIsWhatItWas() async throws {
        let server = PhotoStub.server(), clinic = UUID()
        PhotoStub.answer = { _ in (200, Data("{}".utf8)) }
        try await AdminRepository.sendMessage(clinic: clinic, audience: .everyone, body: "See you there", to: server)
        struct Before: Encodable { let p_clinic: UUID; let p_audience: String; let p_body: String }
        let old = PhotoStub.server()
        try await old.rpc("send_clinic_message", params: Before(p_clinic: clinic, p_audience: "everyone", p_body: "See you there")).execute()
        let before = try XCTUnwrap(PhotoStub.asked.last?.body)
        _ = PhotoStub.server()
        try await AdminRepository.sendMessage(clinic: clinic, audience: .everyone, body: "See you there", to: server)
        let now = try XCTUnwrap(PhotoStub.asked.last?.body)
        XCTAssertEqual(try keys(now).keys.sorted(), ["p_audience", "p_body", "p_clinic"])
        XCTAssertEqual(now.count, before.count)
        XCTAssertEqual(try keys(now) as NSDictionary, try keys(before) as NSDictionary)
    }

    func testWithPhotosTheirNamesGoInOrder() async throws {
        let server = PhotoStub.server()
        PhotoStub.answer = { _ in (200, Data("{}".utf8)) }
        try await AdminRepository.sendMessage(clinic: UUID(), audience: .in_, body: "x", photos: ["c/2.jpg", "c/1.jpg"], to: server)
        XCTAssertEqual(try keys(PhotoStub.asked[0].body)["p_photo_paths"] as? [String], ["c/2.jpg", "c/1.jpg"])
    }

    func testAnUploadIsTheBytesAndTheClinic() async throws {
        let server = PhotoStub.server(), clinic = UUID(uuidString: "D0000000-0000-0000-0000-00000000000A")!
        PhotoStub.answer = { _ in (200, Data(#"{"path":"c/1.jpg"}"#.utf8)) }
        let path = try await ClinicPhotoRepository.upload(Data([0xFF, 0xD8, 7]), clinic: clinic, to: server)
        XCTAssertEqual(path, "c/1.jpg")
        let sent = PhotoStub.asked[0]
        XCTAssertEqual(sent.request.httpMethod, "POST")
        XCTAssertEqual(sent.request.url?.absoluteString,
                       "http://stub.test/functions/v1/clinic-photo-upload?clinic_id=d0000000-0000-0000-0000-00000000000a")
        XCTAssertEqual(sent.request.value(forHTTPHeaderField: "Content-Type"), "image/jpeg")
        XCTAssertEqual(sent.body, Data([0xFF, 0xD8, 7]))
    }

    private func photo(_ path: String, user: UUID = UUID(),
                       token: @escaping @Sendable () async throws -> String = { "hers" }) async throws -> Data {
        try await ClinicPhotoRepository.photo(path, from: PhotoStub.server(), over: PhotoStub.session(), user: user, token: token)
    }

    func testAPhotoIsAPlainSignedInDownload() async throws {
        PhotoStub.answer = { _ in (200, Data([1, 2, 3])) }
        let data = try await photo("c/\(UUID()).jpg")
        XCTAssertEqual(data, Data([1, 2, 3]))
        let asked = try XCTUnwrap(PhotoStub.asked.first?.request)
        XCTAssertEqual(PhotoStub.asked.count, 1)
        XCTAssertEqual(asked.httpMethod, "GET")
        XCTAssertTrue(asked.url!.path.hasPrefix("/storage/v1/object/clinic-photos/c/"), asked.url!.path)
        XCTAssertEqual(asked.value(forHTTPHeaderField: "Authorization"), "Bearer hers")
    }

    func testAPhotoIsReadOnceForOnePersonAndNeverForTheNext() async throws {
        let path = "c/\(UUID()).jpg", her = UUID()
        PhotoStub.answer = { _ in (200, Data([1])) }
        _ = try await photo(path, user: her)
        PhotoStub.answer = { _ in (200, Data([2])) }
        let again = try await photo(path, user: her), next = try await photo(path)
        XCTAssertEqual(again, Data([1]), "from memory")
        XCTAssertEqual(next, Data([2]), "another person asks the server")
        ClinicPhotoRepository.forgetAll()
        let after = try await photo(path, user: her)
        XCTAssertEqual(after, Data([2]), "nothing is kept past a sign-out")
    }

    private func state(_ bytes: @escaping @Sendable () async throws -> Data) async -> String {
        switch await PhotoState.read(longSide: 100, bytes) {
        case nil: return "nothing"
        case .loading?: return "loading"
        case .image?: return "image"
        case .removed?: return "removed"
        case .failed?: return "failed"
        }
    }

    /// Storage answers a missing object with HTTP 400 and "404" in the body.
    func testRemovedIsOnlyWhatTheServerSaysIsGone() async throws {
        let gone = #"{"statusCode":"404","error":"not_found","message":"Object not found"}"#
        func answered(_ status: Int, _ body: String, token: @escaping @Sendable () async throws -> String = { "hers" }) async -> String {
            PhotoStub.answer = { _ in (status, Data(body.utf8)) }
            return await state { try await self.photo("c/\(UUID()).jpg", token: token) }
        }
        let removed = await answered(400, gone)
        XCTAssertEqual(removed, "removed")
        let down = await answered(503, "busy")
        XCTAssertEqual(down, "failed")
        let odd = await answered(200, "not a picture")
        XCTAssertEqual(odd, "failed")
        // A login that could not be renewed must not ask as nobody, whom the
        // server answers "not found".
        let signedOut = await answered(400, gone, token: { throw URLError(.timedOut) })
        XCTAssertEqual(signedOut, "failed")
        XCTAssertTrue(PhotoStub.asked.isEmpty)
        PhotoStub.answer = { _ in throw URLError(.notConnectedToInternet) }
        let offline = await state { try await self.photo("c/\(UUID()).jpg") }
        XCTAssertEqual(offline, "failed")
        let left = await state { throw CancellationError() }
        XCTAssertEqual(left, "nothing", "the page closed: no line")
        let jpeg = try picture(300, 200, halves)
        let shown = await state { jpeg }
        XCTAssertEqual(shown, "image")
    }

    // MARK: - one message, tried again

    /// A server that stores photos and messages as the real one does: a photo
    /// is on one message only.
    @MainActor private final class Server {
        var uploads: [Data] = []
        var sent: [(text: String, paths: [String])] = []
        var failUploadAt: Int?
        var loseAnswer = false
        var refuse: PostgrestError?

        func upload(_ jpeg: Data) throws -> String {
            if failUploadAt == uploads.count { failUploadAt = nil; throw URLError(.timedOut) }
            uploads.append(jpeg)
            return "c/\(uploads.count).jpg"
        }
        func deliver(_ text: String, _ paths: [String]) throws {
            if let refuse { self.refuse = nil; throw refuse }
            if sent.contains(where: { !Set($0.paths).isDisjoint(with: paths) }) { throw refusal("photo_in_use") }
            sent.append((text, paths))
            if loseAnswer { loseAnswer = false; throw URLError(.networkConnectionLost) }
        }
    }

    @MainActor private func draft(_ count: Int) async throws -> PhotoDraft {
        let draft = PhotoDraft()
        let reads: [@Sendable () async throws -> Data?] = try (1...count).map { n in
            let jpeg = try picture(100 * n, 100, halves)
            return { jpeg }
        }
        await draft.add(reads)
        XCTAssertEqual(draft.photos.count, count)
        return draft
    }

    @MainActor private func send(_ draft: PhotoDraft, _ text: String, _ server: Server) async -> String? {
        await draft.send(text, upload: { try server.upload($0) }, deliver: { try server.deliver(text, $0) })
    }

    @MainActor func testAnUploadThatFailedIsTheOnlyOneTriedAgain() async throws {
        let draft = try await draft(3), server = Server()
        server.failUploadAt = 1
        let first = await send(draft, "Hi", server)
        XCTAssertEqual(first, "Couldn't reach the server. Check your connection.", "no message went, so not 'may have'")
        XCTAssertTrue(server.sent.isEmpty)
        let second = await send(draft, "Hi", server)
        XCTAssertNil(second)
        XCTAssertEqual(server.uploads, draft.photos.map(\.jpeg), "each once, in the order picked")
        XCTAssertEqual(server.sent.map(\.paths), [["c/1.jpg", "c/2.jpg", "c/3.jpg"]])
    }

    @MainActor func testASendThatWasRefusedDoesNotUploadAgain() async throws {
        let draft = try await draft(2), server = Server()
        server.refuse = refusal("message_too_long")
        let first = await send(draft, "Too long", server)
        XCTAssertEqual(first, "Keep the message under 2,000 characters.")
        let second = await send(draft, "Short", server)
        XCTAssertNil(second)
        XCTAssertEqual(server.uploads.count, 2)
    }

    /// Uploads take seconds. Cancel, or a sheet that closed, in that time stops
    /// the message: nothing more uploads, nothing goes, and nothing says it did.
    @MainActor func testAMessageStoppedWhileItsPhotosUploadDoesNotGo() async throws {
        let draft = try await draft(3)
        var uploads = 0, sent = 0
        func send() async -> String? {
            await draft.send("Hi", upload: { _ in
                uploads += 1
                if uploads == 2 { draft.stop() }
                return "c/\(uploads).jpg"
            }, deliver: { _ in sent += 1 })
        }
        draft.begin()
        let first = await send()
        XCTAssertEqual(first, "The message didn't send.")
        XCTAssertEqual([uploads, sent], [2, 0])
        draft.begin()
        let second = await send()
        XCTAssertNil(second)
        XCTAssertEqual([uploads, sent], [3, 1])
    }

    /// Cancel works until the message itself has left, and not after.
    @MainActor func testCancelIsOffOnlyOnceTheMessageHasLeft() async throws {
        let draft = try await draft(1)
        var uploading: Bool?, leaving: Bool?
        draft.begin()
        let line = await draft.send("Hi", upload: { _ in uploading = draft.left; return "c/1.jpg" },
                                    deliver: { _ in leaving = draft.left })
        XCTAssertNil(line)
        XCTAssertEqual(uploading, false)
        XCTAssertEqual(leaving, true)
        XCTAssertFalse(draft.left, "and the next one can be canceled again")
    }

    @MainActor func testPhotosAloneAskForWords() async throws {
        let none = PhotoDraft(), draft = try await draft(1)
        XCTAssertFalse(none.needsWords(""), "nothing picked: the sheet is as it was")
        XCTAssertTrue(draft.needsWords(" \n"))
        XCTAssertFalse(draft.needsWords("Hi"))
    }

    /// What the app tells Apple it collects, and the sentence it no longer
    /// needs: the picker asks for no permission.
    func testApplesPrivacyListHasThePhotos() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
        let rows = try XCTUnwrap(plist?["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        for kind in ["NSPrivacyCollectedDataTypePhotosorVideos", "NSPrivacyCollectedDataTypeOtherDiagnosticData"] {
            let row = try XCTUnwrap(rows.first { $0["NSPrivacyCollectedDataType"] as? String == kind }, kind)
            XCTAssertEqual(row["NSPrivacyCollectedDataTypeLinked"] as? Bool, true)
            XCTAssertEqual(row["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
            XCTAssertEqual(row["NSPrivacyCollectedDataTypePurposes"] as? [String], ["NSPrivacyCollectedDataTypePurposeAppFunctionality"])
        }
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription"))
    }

    /// It went out and only the answer was lost: Send again is the same
    /// message, not a second one.
    @MainActor func testALostAnswerIsNotASecondMessage() async throws {
        let draft = try await draft(1), server = Server()
        server.loseAnswer = true
        let first = await send(draft, "Hi", server)
        XCTAssertEqual(first, "The message may have been sent, but the server didn't answer.")
        let second = await send(draft, "Hi", server)
        XCTAssertNil(second)
        XCTAssertEqual(server.sent.count, 1)
        XCTAssertEqual(server.uploads.count, 1)
    }

    /// Other words after a lost answer are another message, which needs its
    /// own copy of the photo.
    @MainActor func testOtherWordsAfterALostAnswerStillGo() async throws {
        let draft = try await draft(1), server = Server()
        server.loseAnswer = true
        _ = await send(draft, "Hi", server)
        let changed = await send(draft, "Hi all", server)
        XCTAssertEqual(changed, "The message didn't send.")
        let again = await send(draft, "Hi all", server)
        XCTAssertNil(again)
        XCTAssertEqual(server.sent.map(\.text), ["Hi", "Hi all"])
    }

    @MainActor func testARemovedPhotoIsNotSent() async throws {
        let draft = try await draft(2), server = Server()
        draft.remove(draft.photos[0].id)
        _ = await send(draft, "Hi", server)
        XCTAssertEqual(server.uploads, draft.photos.map(\.jpeg))
        XCTAssertEqual(server.sent[0].paths.count, 1)
    }

    @MainActor func testOneBadPhotoIsSaidAndTheRestAreKept() async throws {
        let draft = PhotoDraft(), good = try picture(50, 50, halves)
        await draft.add([{ good }, { nil }, { Data("x".utf8) }, { throw URLError(.timedOut) }, { good }])
        XCTAssertEqual(draft.photos.count, 2)
        XCTAssertEqual(draft.preparing, 0)
        XCTAssertEqual(draft.error, "Couldn't add that photo.")
        await draft.add([{ good }])
        XCTAssertNil(draft.error)
    }

    @MainActor func testTheRecapSaysHowManyPhotosGo() {
        XCTAssertEqual(PhotoDraft.recap(to: "Everyone", "Hi", photos: 0), "To Everyone:\n\nHi", "as it was")
        XCTAssertEqual(PhotoDraft.recap(to: "Everyone", "Hi", photos: 1), "To Everyone:\n\nHi\n\nWith 1 photo.")
        XCTAssertEqual(PhotoDraft.recap(to: "Everyone", "Hi", photos: 2), "To Everyone:\n\nHi\n\nWith 2 photos.")
    }
}
