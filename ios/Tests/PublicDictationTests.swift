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
    var pcm = Data(), ended = false, cancelled = false
    init(_ callback: @escaping @Sendable (SeedStreamingSession.Event) -> Void) { self.callback = callback }
    func start(_ request: URLRequest, appID: String, context: String?, removeFillers: Bool, sentenceSilence: Int?) { }
    func appendPCM16(_ pcm: Data) { self.pcm.append(pcm) }
    func finish() { ended = true }
    func cancel() { cancelled = true }
}

@MainActor final class PublicDictationTests: XCTestCase {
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
    }
    func testCloudAuthFailureStopsAndRejectsLateResult() async throws {
        let capture = PublicTestCapture(); var streams: [PublicTestStream] = []
        let session = KeyboardVoiceSession(capture: capture, configuration: { .init(seedKey: "", publicService: true) },
            makeStream: { let stream = PublicTestStream($0); streams.append(stream); return stream }, cloudAvailable: { true })
        let id = UUID(); session.command(command(id, .recording)); capture.audio(id)
        streams[0].callback(.failed(.auth)); streams[1].callback(.failed(.auth)); try await settle()
        XCTAssertEqual(streams.count, 2); XCTAssertTrue(capture.stopped); XCTAssertNil(session.activeID)
        let reply = try XCTUnwrap(session.reply); XCTAssertNotNil(reply.error); session.acknowledge(reply)
        streams[0].callback(.final(.init(text: "Late", definiteUtterances: 1)))
        try await settle(); XCTAssertNil(session.reply)
    }
}
