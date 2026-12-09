import AVFoundation
import XCTest
@testable import vvhisper

private actor PreviewProbe {
    private var calls: [Int] = []
    private var pending: [CheckedContinuation<String, Never>] = []
    func recognize(_ audio: DictationAudio) async -> String {
        calls.append(audio.samples.count)
        return await withCheckedContinuation { pending.append($0) }
    }
    func counts() -> [Int] { calls }
    func resolve(_ text: String) { pending.removeFirst().resume(returning: text) }
}

final class LocalDictationStreamingTests: XCTestCase {
    private static func waitForCalls(_ count: Int, probe: PreviewProbe) async throws {
        for _ in 0..<200 {
            if await probe.counts().count >= count { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("Inference did not start")
        throw DictationError("Test timeout")
    }

    @MainActor
    func testPreviewCoalescesAudioAndStopsLateResults() async throws {
        let probe = PreviewProbe()
        var output: [String] = []
        let preview = LocalDictationPreview(recognize: { await probe.recognize($0) }, onText: { output.append($0) })
        preview.append([Float](repeating: 0.1, count: 16_000))
        try await Self.waitForCalls(1, probe: probe)
        preview.append([Float](repeating: 0.1, count: 8_000))
        preview.append([Float](repeating: 0.1, count: 8_000))
        let first = await probe.counts()
        XCTAssertEqual(first, [16_000])
        await probe.resolve("你好")
        try await Self.waitForCalls(2, probe: probe)
        XCTAssertEqual(output, ["你好"])
        let second = await probe.counts()
        XCTAssertEqual(second, [16_000, 32_000]) // no queued 24,000-sample request
        preview.stop()
        preview.append([Float](repeating: 0.1, count: 8_000))
        await probe.resolve("late result")
        await preview.stopAndWait()
        XCTAssertEqual(output, ["你好"])
        XCTAssertTrue(preview.stopped)
    }

    func testFinalWaitsForPreviewAndAlwaysUsesFullRecording() async throws {
        let probe = PreviewProbe()
        let inference = LocalDictationInference { _, audio in await probe.recognize(audio) }
        let preview = Task { try await inference.preview(DictationAudio(samples: [0.1]), provider: .senseVoice) }
        try await Self.waitForCalls(1, probe: probe)
        let skipped = try await inference.preview(DictationAudio(samples: [0.1, 0.1]), provider: .senseVoice)
        XCTAssertNil(skipped)
        let final = Task { try await inference.final(DictationAudio(samples: [0.1, 0.1, 0.1]), provider: .senseVoice) }
        await probe.resolve("partial")
        try await Self.waitForCalls(2, probe: probe)
        await probe.resolve("complete recording")
        let partialText = try await preview.value
        let finalText = try await final.value
        let calls = await probe.counts()
        XCTAssertEqual(partialText, "partial")
        XCTAssertEqual(finalText, "complete recording")
        XCTAssertEqual(calls, [1, 3])
    }

    func testCancelledInferenceNeverReturnsText() async throws {
        let probe = PreviewProbe()
        let inference = LocalDictationInference { _, audio in await probe.recognize(audio) }
        let task = Task { try await inference.final(DictationAudio(samples: [0.1]), provider: .parakeet) }
        try await Self.waitForCalls(1, probe: probe)
        task.cancel()
        await probe.resolve("must not insert")
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        let next = Task { try await inference.final(DictationAudio(samples: [0.1, 0.1]), provider: .parakeet) }
        try await Self.waitForCalls(2, probe: probe)
        await probe.resolve("next hold")
        let result = try await next.value
        XCTAssertEqual(result, "next hold")
    }

    @MainActor
    func testRecordedAudioProducesStableLocalPreviewsAndFullFinals() async throws {
        guard let path = ProcessInfo.processInfo.environment["VVHISPER_ADDITIONAL_ASR_FIXTURES"] else {
            throw XCTSkip("Set local ASR fixtures to verify live native previews.")
        }
        for (provider, filename) in [(DictationProvider.senseVoice, "audio/zh-1-01.wav"), (.parakeet, "audio/parakeet-english.wav")] {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: path).appendingPathComponent(filename))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            let audio = DictationAudio(samples: samples)
            let engine = LocalDictationEngine(provider: provider)
            let expected = try await engine.transcribe(audio, language: "") // warm the shared model
            XCTAssertFalse(expected.isEmpty)
            var output: [String] = []
            let preview = LocalDictationPreview(recognize: {
                try await LocalDictationInference.shared.preview($0, provider: provider)
            }, onText: { output.append($0) })
            let split = samples.count / 2
            preview.append(Array(samples[..<split]))
            for _ in 0..<1000 {
                if output.count >= 1 { break }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            XCTAssertEqual(output.count, 1)
            preview.append(Array(samples[split...]))
            for _ in 0..<1000 {
                if output.count >= 2 { break }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            await preview.stopAndWait()
            XCTAssertEqual(output.count, 2)
            if output.count == 2 {
                XCTAssertFalse(DictationTypewriterPlan.growth(shown: "", previous: output[0], latest: output[1]).isEmpty)
            }
            let final = try await engine.transcribe(audio, language: "")
            XCTAssertEqual(final, expected)
        }
    }

    func testLocalPreferenceIsIndependentOfSeed() throws {
        let name = "LocalStreamingTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(DictationSettings.load(from: defaults).localStreaming)
        var settings = DictationSettings()
        settings.provider = .senseVoice
        settings.localStreaming = false
        settings.seedStreaming = true
        settings.save(to: defaults)
        let loaded = DictationSettings.load(from: defaults)
        XCTAssertFalse(loaded.localStreaming)
        XCTAssertTrue(loaded.seedStreaming)
        XCTAssertTrue(DictationProvider.parakeet.supportsLocalStreaming)
        XCTAssertFalse(DictationProvider.seedASR.supportsLocalStreaming)
    }
}
