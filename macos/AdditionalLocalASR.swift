import Foundation
import CoreML
@preconcurrency import FluidAudio

enum AdditionalLocalModel: String, CaseIterable, Sendable {
    case parakeet
    var title: String {
        switch self {
        case .parakeet: return "Parakeet TDT 0.6B v3"
        }
    }
    var detail: String {
        switch self {
        case .parakeet: return "English and European languages; no Chinese · 483 MB"
        }
    }
    var engine: AdditionalLocalASREngine {
        switch self {
        case .parakeet: return .parakeet
        }
    }
}

/// Native inference only. Downloads are explicit Settings actions; neither loader
/// uses a Hub/network resolver. Keep generation off the main actor.
actor AdditionalLocalASREngine: DictationEngine {
    static let parakeet = AdditionalLocalASREngine(.parakeet)
    private let kind: AdditionalLocalModel
    private var parakeetModel: AsrManager?
    private var preparing = false
    private var transcribing = false
    init(_ kind: AdditionalLocalModel) { self.kind = kind }

    func prepare(allowDownload: Bool, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        try Task.checkCancellation()
        if parakeetModel != nil { return }
        guard !preparing else { throw DictationError("The local model is preparing. Try again shortly.") }
        preparing = true
        defer { preparing = false }
        do {
            let folder = try await LocalASRModelCache(kind).prepare(allowDownload: allowDownload, progress: progress)
            try Task.checkCancellation()
            switch kind {
            case .parakeet:
                let models = try AsrModels.loadLocal(from: folder, version: .v3)
                let manager = AsrManager()
                try await manager.loadModels(models)
                try Task.checkCancellation()
                parakeetModel = manager
            }
        } catch is CancellationError { throw CancellationError() }
        catch { throw DictationError("The local model could not be prepared. Open Dictation Settings and try again.") }
    }

    func transcribe(_ audio: DictationAudio, language: String) async throws -> String {
        try Task.checkCancellation()
        guard !audio.samples.isEmpty else { return "" }
        guard audio.samples.allSatisfy(\.isFinite) else { throw DictationError("The recording contains invalid audio.") }
        guard !transcribing else { throw DictationError("The local model is busy. Try again shortly.") }
        transcribing = true
        defer { transcribing = false }
        try await prepare(allowDownload: false)
        var text: String
        switch kind {
        case .parakeet:
            guard let model = parakeetModel else { throw DictationError("Prepare the local model in Settings first.") }
            var state = try TdtDecoderState()
            text = try await model.transcribe(audio.samples, decoderState: &state).text
        }
        try Task.checkCancellation()
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
