import Foundation

/// Serializes native recognition across holds. Finals wait in order; previews
/// never queue behind other work, so a slow model cannot build a preview backlog.
actor LocalDictationInference {
    typealias Recognize = @Sendable (DictationProvider, DictationAudio) async throws -> String
    static let shared = LocalDictationInference { provider, audio in
        switch provider {
        case .senseVoice: return try await SenseVoiceDictationEngine.shared.transcribe(audio, language: "")
        case .parakeet: return try await AdditionalLocalASREngine.parakeet.transcribe(audio, language: "")
        default: throw DictationError("The local model is unavailable.")
        }
    }
    private let recognize: Recognize
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(recognize: @escaping Recognize) { self.recognize = recognize }

    private func release() {
        if waiters.isEmpty { busy = false }
        else { waiters.removeFirst().resume() }
    }

    func final(_ audio: DictationAudio, provider: DictationProvider) async throws -> String {
        try Task.checkCancellation()
        if busy { await withCheckedContinuation { waiters.append($0) } }
        else { busy = true }
        defer { release() }
        try Task.checkCancellation()
        let result = try await recognize(provider, audio)
        try Task.checkCancellation()
        return result
    }

    func preview(_ audio: DictationAudio, provider: DictationProvider) async throws -> String? {
        try Task.checkCancellation()
        guard !busy else { return nil }
        busy = true
        defer { release() }
        let result = try await recognize(provider, audio)
        try Task.checkCancellation()
        return result
    }
}

struct LocalDictationEngine: DictationEngine {
    let provider: DictationProvider
    func transcribe(_ audio: DictationAudio, language: String) async throws -> String {
        try await LocalDictationInference.shared.final(audio, provider: provider)
    }
}

/// Re-transcribes a growing recording; this is a preview, not a native streaming
/// decoder. Capture callbacks already hop to the main actor for hold ownership.
@MainActor
final class LocalDictationPreview {
    typealias Recognize = @Sendable (DictationAudio) async throws -> String?
    private let recognize: Recognize
    private let onText: (String) -> Void
    private var samples: [Float] = []
    private var lastScheduledCount = 0
    private var task: Task<Void, Never>?
    private(set) var stopped = false
    private static let maximumSamples = 300 * 16_000

    init(recognize: @escaping Recognize, onText: @escaping (String) -> Void) {
        self.recognize = recognize
        self.onText = onText
    }

    func append(_ incoming: [Float]) {
        guard !stopped else { return }
        let remaining = max(0, Self.maximumSamples - samples.count)
        samples.append(contentsOf: incoming.prefix(remaining))
        schedule()
    }

    private func schedule() {
        // Start after one second; refresh every 0.5 s for short holds, up to
        // every 5 s at the five-minute capture limit. Only one inference runs.
        let interval = max(8_000, samples.count / 60)
        guard !stopped, task == nil, samples.count >= 16_000,
              samples.count - lastScheduledCount >= interval else { return }
        lastScheduledCount = samples.count
        let audio = DictationAudio(samples: samples)
        guard audio.rms > 0.000_1 else { return }
        task = Task { [weak self, recognize] in
            let text = try? await recognize(audio)
            guard let self else { return }
            if !self.stopped, !Task.isCancelled, let text, !text.isEmpty {
                // Deliver repeated hypotheses too: the typewriter uses agreement
                // between consecutive previews to decide which words are stable.
                self.onText(text)
            }
            self.task = nil
            if !self.stopped { self.schedule() }
        }
    }

    func stop() {
        stopped = true
        samples.removeAll(keepingCapacity: false)
        task?.cancel()
    }

    func stopAndWait() async {
        stop()
        await task?.value
    }
}
