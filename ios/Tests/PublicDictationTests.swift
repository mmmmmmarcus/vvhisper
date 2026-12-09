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
    func testImportedProfileUsesDirectProvidersWithoutBackend() throws {
        XCTAssertNil(ServiceSession.baseURL)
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
        XCTAssertFalse(defaults.publicService)
        XCTAssertFalse(defaults.seedKey.isEmpty)
        XCTAssertFalse(defaults.arkKey?.isEmpty ?? true)
    }
    private func command(_ id: UUID, _ phase: VoiceCommand.Phase) -> VoiceCommand {
        .init(id: id, phase: phase, updatedAt: Date())
    }
    private func settle() async throws { try await Task.sleep(for: .milliseconds(30)) }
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
