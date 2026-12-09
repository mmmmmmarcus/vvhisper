import AVFoundation
import CoreML
import CryptoKit
import XCTest
@testable import vvhisper

final class SenseVoiceTests: XCTestCase {
    func testPreparedModelMatchesBenchmarkedChineseAndMixedSamples() async throws {
        guard let path = ProcessInfo.processInfo.environment["VVHISPER_SENSEVOICE_FIXTURES"] else {
            throw XCTSkip("Set VVHISPER_SENSEVOICE_FIXTURES for local model inference verification.")
        }
        struct Fixture: Decodable { let model: String; let file: String; let hypothesis: String }
        let root = URL(fileURLWithPath: path)
        let fixtures = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: root.appendingPathComponent("transcripts.json")))
            .filter { $0.model == "sense" }
        XCTAssertEqual(fixtures.count, 16)
        let engine = SenseVoiceDictationEngine()
        try await engine.prepare(allowDownload: false)
        for fixture in fixtures {
            let file = try AVAudioFile(forReading: root.appendingPathComponent(fixture.file))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            XCTAssertEqual(buffer.format.sampleRate, 16_000)
            let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            let actual = try await engine.transcribe(DictationAudio(samples: samples), language: "")
            XCTAssertEqual(actual, fixture.hypothesis, fixture.file)
        }
    }

    func testSenseVoiceNoticesAreCompactAndPointToSetup() {
        let notice = DictationNotice.failure("SenseVoice could not process the recording.")
        XCTAssertEqual(notice, .senseVoice)
        XCTAssertLessThanOrEqual(notice.title.count, 30)
        XCTAssertLessThanOrEqual(notice.message.count, 65)
    }

    func testProviderPersistsWithoutCloudCredentialsOrChangingOtherPreferences() throws {
        let name = "SenseVoiceTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var settings = DictationSettings()
        settings.provider = .senseVoice
        settings.language = "zh-CN"
        settings.polishDictation = false
        settings.save(to: defaults)
        XCTAssertEqual(DictationSettings.load(from: defaults), settings)
        XCTAssertFalse(DictationProvider.senseVoice.needsAPIKey)
        XCTAssertNil(DictationKeychain.key(for: .senseVoice))
    }

    func testCTCBlankSeparatesRepeatedTokensAndMetadataDoesNotBecomeText() {
        let vocabulary = ["<unk>", "<|zh|>", "你", "好", "▁API", "<|NEUTRAL|>"]
        XCTAssertEqual(SenseVoiceDecoding.text(ids: [1, 1, 5, 2, 2, 0, 2, 3, 3, 4], vocabulary: vocabulary), "你你好 API")
        XCTAssertEqual(SenseVoiceDecoding.text(ids: [0, 1, 5, 0], vocabulary: vocabulary), "")
    }

    func testOversizeFeaturesFailInsteadOfBeingSilentlyTruncated() throws {
        XCTAssertEqual(try SenseVoiceDecoding.bucket(frames: 129), 256)
        XCTAssertEqual(try SenseVoiceDecoding.bucket(frames: 1800), 1800)
        XCTAssertThrowsError(try SenseVoiceDecoding.bucket(frames: 1801))
        XCTAssertThrowsError(try SenseVoiceDecoding.bucket(frames: 0))
    }

    func testLongHoldsKeepEverySampleAndPreferQuietBoundaries() {
        var samples = [Float](repeating: 0.5, count: 300 * 16_000)
        for i in (75 * 16_000)..<(76 * 16_000) { samples[i] = 0 }
        let chunks = SenseVoiceDecoding.chunks(samples)
        XCTAssertEqual(chunks.first?.lowerBound, 0)
        XCTAssertEqual(chunks.last?.upperBound, samples.count)
        XCTAssertEqual(chunks.reduce(0) { $0 + $1.count }, samples.count)
        XCTAssertTrue(chunks.allSatisfy { !$0.isEmpty && $0.count <= SenseVoiceDecoding.maximumChunkSamples })
        XCTAssertTrue((75 * 16_000...76 * 16_000).contains(chunks[0].upperBound))
        for pair in zip(chunks, chunks.dropFirst()) { XCTAssertEqual(pair.0.upperBound, pair.1.lowerBound) }
        XCTAssertTrue(SenseVoiceDecoding.chunks([]).isEmpty)
    }

    func testLogitsDecodeAndRejectNonFiniteValues() throws {
        let logits = try MLMultiArray(shape: [1, 2, 3], dataType: .float32)
        for (i, value) in [Float(-2), -1, 3, 4, 2, 1].enumerated() { logits[i] = NSNumber(value: value) }
        XCTAssertEqual(try SenseVoiceDecoding.tokenIDs(logits: logits, frames: 2, vocabularyCount: 3), [2, 0])
        XCTAssertThrowsError(try SenseVoiceDecoding.tokenIDs(logits: logits, frames: 3, vocabularyCount: 3))
        logits[0] = NSNumber(value: Float.nan)
        XCTAssertThrowsError(try SenseVoiceDecoding.tokenIDs(logits: logits, frames: 2, vocabularyCount: 3))
    }

    func testHalfPrecisionLogitsRespectBothPaddedStrides() throws {
        let storage = UnsafeMutablePointer<Float16>.allocate(capacity: 16)
        storage.initialize(repeating: 1000, count: 16)
        let logits = try MLMultiArray(dataPointer: storage, shape: [1, 2, 3], dataType: .float16,
                                     strides: [16, 8, 2], deallocator: { $0.deallocate() })
        storage[0] = -2; storage[2] = -1; storage[4] = 3
        storage[8] = 4; storage[10] = 2; storage[12] = 1
        XCTAssertEqual(try SenseVoiceDecoding.tokenIDs(logits: logits, frames: 2, vocabularyCount: 3), [2, 0])
    }

    func testCacheRejectsSameSizeCorruptionAndMissingFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data("model".utf8)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let artifacts = [SenseVoiceModelCache.Artifact(path: "weights.bin", bytes: data.count, sha256: hash)]
        XCTAssertThrowsError(try SenseVoiceModelCache.validate(root, artifacts: artifacts))
        try data.write(to: root.appendingPathComponent("weights.bin"))
        XCTAssertNoThrow(try SenseVoiceModelCache.validate(root, artifacts: artifacts))
        try Data("xxxxx".utf8).write(to: root.appendingPathComponent("weights.bin"))
        XCTAssertThrowsError(try SenseVoiceModelCache.validate(root, artifacts: artifacts))
    }

    func testCancelledRecognitionNeverLoadsAModel() async {
        let task = Task { () throws -> String in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await SenseVoiceDictationEngine().transcribe(DictationAudio(samples: [0.1]), language: "")
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}
