import CryptoKit
import XCTest
@testable import vvhisper

@MainActor private final class PublicTestCapture: KeyboardAudioCapture {
    var onAudio: ((UUID, Data, Double) -> Void)?
    var onFailure: ((UUID, String) -> Void)?
    var stopped = true
    func start(id: UUID) { stopped = false }
    func stop() { stopped = true }
    func audio(_ id: UUID) { onAudio?(id, Data([1, 0, 2, 0]), 0.1) }
}
@MainActor private final class PublicTestStream: KeyboardSpeechStream {
    let callback: @Sendable (SeedStreamingSession.Event) -> Void
    var requiresActivation = false
    var waitingForKeys = false
    var pcm = Data(), ended = false, cancelled = false
    init(_ callback: @escaping @Sendable (SeedStreamingSession.Event) -> Void) { self.callback = callback }
    func start(_ request: URLRequest, appID: String, context: String?, removeFillers: Bool, twoPass: Bool) { }
    func appendPCM16(_ pcm: Data) { self.pcm.append(pcm) }
    func finish() { ended = true }
    func cancel() { cancelled = true }
}

@MainActor final class PublicDictationTests: XCTestCase {
    func testBeijingPoolSlots() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        for (hour, start, next) in [(7, 20, 8), (8, 8, 20), (19, 8, 20), (20, 20, 8), (23, 20, 8)] {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: hour)))
            let window = VoiceRefreshSchedule.window(at: date)
            XCTAssertEqual(calendar.component(.hour, from: window.start), start)
            XCTAssertEqual(calendar.component(.hour, from: window.next), next)
            XCTAssertLessThanOrEqual(window.start, date)
            XCTAssertGreaterThan(window.next, date)
            XCTAssertEqual(window.next.timeIntervalSince(window.start), 43200)
            XCTAssertEqual(Int(window.start.timeIntervalSince1970) % 43200, 0)
        }
    }

    func testColdAuthorizationRemainsBoundedAndCancellable() async throws {
        let capture = PublicTestCapture()
        var streams: [PublicTestStream] = []
        let session = KeyboardVoiceSession(capture: capture, configuration: { .init(seedKey: "", publicService: true) },
            makeStream: { let stream = PublicTestStream($0); stream.waitingForKeys = true
                streams.append(stream); return stream }, cloudAvailable: { true })
        let id = UUID(), now = Date()
        session.command(command(id, .recording), at: now)
        capture.audio(id)
        session.command(command(id, .finish), at: now)
        session.tick(at: now.addingTimeInterval(12.1))
        XCTAssertEqual(streams.count, 2)
        XCTAssertTrue(streams[0].cancelled)
        XCTAssertEqual(streams.last?.pcm, Data([1, 0, 2, 0]))
        session.cancel()
        streams.last?.callback(.final(.init(text: "Late", definiteUtterances: 1)))
        try await settle()
        XCTAssertNil(session.reply)
    }

    func testShortHoldWaitsForColdAuthorizationWithoutReplaying() async throws {
        let capture = PublicTestCapture()
        var streams: [PublicTestStream] = []
        let session = KeyboardVoiceSession(capture: capture, configuration: { .init(seedKey: "", publicService: true) },
            makeStream: { let stream = PublicTestStream($0); stream.waitingForKeys = true
                streams.append(stream); return stream }, cloudAvailable: { true })
        let id = UUID(), now = Date()
        session.command(command(id, .recording), at: now)
        capture.audio(id)
        session.command(command(id, .finish), at: now.addingTimeInterval(0.4))
        session.tick(at: now.addingTimeInterval(7))
        XCTAssertEqual(streams.count, 1)
        XCTAssertTrue(capture.stopped)
        XCTAssertTrue(streams[0].ended)
        XCTAssertEqual(streams[0].pcm, Data([1, 0, 2, 0]))
        streams[0].callback(.final(.init(text: "Hello", definiteUtterances: 1)))
        try await settle()
        XCTAssertTrue(session.reply?.text.contains("Hello") == true)
    }

    func testDirectKeysAndFixedProviderRoutes() throws {
        let now = 1_800_000_000.0
        for (ttl, usable) in [(150.0, false), (151, true), (900, true), (3600, true), (43200, true), (43231, false)] {
            XCTAssertEqual(ServiceSession.DirectKeys(seedKey: "test", arkKey: "ark", expiresAt: now + ttl).usable(at: now), usable)
        }
        for refined in [false, true] {
            let request = DirectSpeechStream.request(refined: refined, key: "test")
            XCTAssertEqual(request.url?.host, "openspeech.bytedance.com")
            XCTAssertEqual(request.url?.lastPathComponent, refined ? "bigmodel_nostream" : "bigmodel_async")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Api-Resource-Id"), "volc.seedasr.sauc.duration")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Api-Key"), "test")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        }
        XCTAssertEqual(try DictationPolisher.request("test", key: "ark").url?.host, "ark.cn-beijing.volces.com")
    }

    func testLocalVoiceProofBindsRequestAndChangesPerAttempt() throws {
        let key = P256.Signing.PrivateKey()
        let token = String(repeating: "a", count: 43)
        for (path, body) in [("v1/asr/live", nil), ("v1/asr/refined", nil), ("v1/polish", Data("abc".utf8))] {
            let proof = try ServiceSession.sign(path: path, body: body, token: token, key: key)
            let fields = proof.components(separatedBy: ".")
            guard fields.count == 5 else { return XCTFail("Invalid request proof") }
            XCTAssertEqual(fields[0], "v2")
            XCTAssertEqual(fields[1], token)
            XCTAssertEqual(fields[3].count, 32)
            let retry = try ServiceSession.sign(path: path, body: body, token: token, key: key)
            XCTAssertNotEqual(fields[3], retry.components(separatedBy: ".")[3])
            let hash = body == nil ? "" : "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
            let message = ["vvhisper-request-v2", token, fields[2], fields[3], body == nil ? "GET" : "POST", "/" + path, hash].joined(separator: "\n")
            let signature = try P256.Signing.ECDSASignature(derRepresentation: XCTUnwrap(Data(base64Encoded: fields[4])))
            XCTAssertTrue(key.publicKey.isValidSignature(signature, for: Data(message.utf8)))
        }
    }

    func testImportedProfileUsesDirectProvidersWithoutBackend() throws {
        try XCTSkipIf(ServiceSession.baseURL != nil, "Direct profile test is for local debug builds")
        let url = try XCTUnwrap(PrivateCredentials.url)
        let original = try? Data(contentsOf: url)
        defer {
            if let original { try? original.write(to: url, options: .atomic) }
            else { try? FileManager.default.removeItem(at: url) }
        }
        try PrivateCredentials.save(.init(settings: .init(), credentials: .init(seedASR: "synthetic-seed", polishing: "synthetic-ark")))
        let configured = try XCTUnwrap(KeyboardVoiceSession.Configuration.load())
        XCTAssertFalse(configured.publicService)
        XCTAssertTrue(configured.seedKey == "synthetic-seed")
        XCTAssertTrue(configured.arkKey == "synthetic-ark")
        try PrivateCredentials.save(.init(settings: .init()))
        let defaults = try XCTUnwrap(KeyboardVoiceSession.Configuration.load())
        XCTAssertTrue(defaults.publicService)
        XCTAssertTrue(defaults.seedKey.isEmpty)
        XCTAssertNil(defaults.arkKey)
        XCTAssertNil(Bundle.main.url(forResource: "credentials", withExtension: "json", subdirectory: "PrivateCredentials"))
    }
    private func command(_ id: UUID, _ phase: VoiceCommand.Phase) -> VoiceCommand {
        .init(id: id, phase: phase, updatedAt: Date())
    }
    private func settle() async throws { try await Task.sleep(for: .milliseconds(30)) }
    func testVoiceActivationWaitsForCloudAndCanRetry() async {
        let host = VoiceHost()
        await host.activate(granted: false) { XCTFail("No activation without permission") }
        XCTAssertFalse(host.enabled)
        await host.activate(granted: true) {
            XCTAssertFalse(host.enabled)
            throw URLError(.userAuthenticationRequired)
        }
        XCTAssertFalse(host.enabled)
        XCTAssertTrue(host.status.contains("authorization"))
        await host.activate(granted: true) { XCTAssertFalse(host.enabled) }
        XCTAssertTrue(host.enabled)
    }
    func testMissingCloudConfigurationDoesNotStartCapture() {
        let capture = PublicTestCapture()
        let session = KeyboardVoiceSession(capture: capture, configuration: { .init(seedKey: "", publicService: true) },
            makeStream: { _ in XCTFail("No stream without configuration"); return PublicTestStream { _ in } }, cloudAvailable: { false })
        session.command(command(UUID(), .recording))
        XCTAssertTrue(capture.stopped); XCTAssertNil(session.activeID)
        XCTAssertNotNil(session.reply?.error)
        XCTAssertEqual(session.reply?.requiresActivation, true)
    }
    func testOnlyDeviceAuthorizationRequestsHost() async throws {
        for deviceFailure in [false, true] {
            let capture = PublicTestCapture()
            var streams: [PublicTestStream] = []
            let session = KeyboardVoiceSession(capture: capture, configuration: { .init(seedKey: "", publicService: true) },
                makeStream: { let stream = PublicTestStream($0); stream.requiresActivation = deviceFailure
                    streams.append(stream); return stream }, cloudAvailable: { true })
            session.command(command(UUID(), .recording))
            streams[0].callback(.failed(.auth))
            try await settle()
            XCTAssertNotNil(session.reply?.error)
            XCTAssertEqual(session.reply?.requiresActivation == true, deviceFailure)
        }
    }
    func testCloudAuthFailureStopsAndRejectsLateResult() async throws {
        let capture = PublicTestCapture(); var streams: [PublicTestStream] = []
        let session = KeyboardVoiceSession(capture: capture, configuration: { .init(seedKey: "", publicService: true) },
            makeStream: { let stream = PublicTestStream($0); streams.append(stream); return stream }, cloudAvailable: { true })
        let id = UUID(); session.command(command(id, .recording)); capture.audio(id)
        streams[0].callback(.failed(.auth)); try await settle()
        XCTAssertEqual(streams.count, 1); XCTAssertTrue(capture.stopped); XCTAssertNil(session.activeID)
        let reply = try XCTUnwrap(session.reply); XCTAssertNotNil(reply.error); session.acknowledge(reply)
        streams[0].callback(.final(.init(text: "Late", definiteUtterances: 1)))
        try await settle(); XCTAssertNil(session.reply)
    }
}
