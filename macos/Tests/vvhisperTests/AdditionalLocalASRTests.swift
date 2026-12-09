import AVFoundation
import XCTest
@testable import vvhisper

final class AdditionalLocalASRTests: XCTestCase {
    func testPickerAndLegacyMigrationPreserveOtherPreferences() throws {
        XCTAssertEqual(DictationProvider.selectable, [.senseVoice, .parakeet, .openAI, .seedASR])
        let suite = "LocalASRTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for provider in [DictationProvider.apple, .whisperKit, .qwen, .parakeet] {
            var settings = DictationSettings()
            settings.provider = provider
            settings.polishDictation = false
            settings.language = "zh-CN"
            settings.save(to: defaults)
            let loaded = DictationSettings.load(from: defaults)
            XCTAssertEqual(loaded.provider, provider.availableProvider)
            if provider == .qwen { XCTAssertEqual(loaded.provider, .senseVoice) }
            XCTAssertFalse(loaded.polishDictation)
            XCTAssertEqual(loaded.language, "zh-CN")
            XCTAssertNil(DictationKeychain.key(for: provider))
        }
    }

    func testManifestPinsAndLanguageDisclosure() throws {
        for model in AdditionalLocalModel.allCases {
            let cache = try LocalASRModelCache(model)
            XCTAssertEqual(cache.revision.count, 40)
            XCTAssertGreaterThan(cache.artifacts.count, 5)
            XCTAssertTrue(cache.artifacts.allSatisfy { $0.bytes > 0 && $0.sha256.count == 64 && !$0.path.contains("..") })
        }
        XCTAssertTrue(AdditionalLocalModel.parakeet.detail.contains("no Chinese"))
        XCTAssertEqual(DictationNotice.failure("The local model could not finish this recording."), .localModel)
    }

    func testCancellationNeverStartsModelPreparation() async throws {
        for kind in AdditionalLocalModel.allCases {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await AdditionalLocalASREngine(kind).transcribe(DictationAudio(samples: [0.1]), language: "")
            }
            do { _ = try await task.value; XCTFail("Expected cancellation") }
            catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        }
    }

    func testLocalModelsTranscribeRecordedFixtures() async throws {
        guard let path = ProcessInfo.processInfo.environment["VVHISPER_ADDITIONAL_ASR_FIXTURES"] else {
            throw XCTSkip("Set VVHISPER_ADDITIONAL_ASR_FIXTURES for native inference verification.")
        }
        struct Fixture: Decodable { let file: String; let expected: String; let model: String }
        let root = URL(fileURLWithPath: path)
        let fixtures = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: root.appendingPathComponent("native-fixtures.json")))
        for kind in AdditionalLocalModel.allCases {
            let engine = AdditionalLocalASREngine(kind)
            try await engine.prepare(allowDownload: false)
            for fixture in fixtures where fixture.model == kind.rawValue {
                let file = try AVAudioFile(forReading: root.appendingPathComponent(fixture.file))
                let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
                try file.read(into: buffer)
                XCTAssertEqual(buffer.format.sampleRate, 16_000)
                let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
                let actual = try await engine.transcribe(DictationAudio(samples: samples), language: "")
                XCTAssertTrue(actual.localizedCaseInsensitiveContains(fixture.expected), "\(kind): \(actual)")
            }
        }
    }
}
