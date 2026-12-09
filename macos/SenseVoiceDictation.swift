// SenseVoiceSmall Core ML adapter. The tensor contract and CTC pipeline follow
// FluidInference/FluidAudio (Apache-2.0); see THIRD_PARTY_NOTICES.md.
import Accelerate
@preconcurrency import CoreML
import Foundation

/// Pure decoding/chunking rules also exercised without loading model weights.
enum SenseVoiceDecoding {
    static let buckets = [128, 256, 512, 1024, 1800]
    static let maximumChunkSamples = 80 * 16_000 // safely below the export's ~108 s limit

    static func bucket(frames: Int) throws -> Int {
        guard frames > 0, let value = buckets.first(where: { $0 >= frames }) else {
            throw DictationError("The recording could not be processed by SenseVoice.")
        }
        return value
    }

    static func text(ids: [Int], vocabulary: [String]) -> String {
        var previous = -1
        var pieces: [String] = []
        for id in ids {
            defer { previous = id }
            guard id != 0, id != previous, vocabulary.indices.contains(id) else { continue }
            let piece = vocabulary[id]
            guard !piece.hasPrefix("<|"), !["<unk>", "<s>", "</s>"].contains(piece) else { continue }
            pieces.append(piece)
        }
        return pieces.joined().replacingOccurrences(of: "▁", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Cover every sample exactly once. Prefer a quiet 100 ms window in the last
    /// ten seconds of a long chunk; never truncate a five-minute dictation hold.
    static func chunks(_ samples: [Float], maximumSamples: Int = maximumChunkSamples) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        while start < samples.count {
            var end = min(samples.count, start + max(160_001, maximumSamples))
            if end < samples.count {
                let window = 1_600
                var bestEnergy = Double.infinity
                for candidate in stride(from: end - 10 * 16_000, through: end - window, by: window) {
                    let energy = samples[candidate..<(candidate + window)].reduce(0.0) { $0 + Double($1) * Double($1) }
                    if energy < bestEnergy { bestEnergy = energy; end = candidate + window / 2 }
                }
            }
            ranges.append(start..<end)
            start = end
        }
        return ranges
    }

    static func tokenIDs(logits: MLMultiArray, frames: Int, vocabularyCount: Int) throws -> [Int] {
        guard logits.shape.count == 3, logits.shape[0].intValue == 1,
              logits.shape[1].intValue >= frames, logits.shape[2].intValue == vocabularyCount,
              frames > 0, vocabularyCount > 0,
              logits.dataType == .float32 || logits.dataType == .float16 else {
            throw DictationError("SenseVoice returned an invalid result.")
        }
        let rowStride = logits.strides[1].intValue
        let tokenStride = logits.strides[2].intValue
        var ids: [Int] = []
        var row = [Float](repeating: 0, count: vocabularyCount)
        for frame in 0..<frames {
            try Task.checkCancellation()
            // Respect Core ML's padded strides. Widen fp16 if the export changes
            // its output storage; do not reinterpret half floats as full floats.
            let offset = frame * rowStride
            if logits.dataType == .float32 {
                let source = logits.dataPointer.assumingMemoryBound(to: Float.self)
                for i in row.indices { row[i] = source[offset + i * tokenStride] }
            } else {
                let source = logits.dataPointer.assumingMemoryBound(to: Float16.self)
                for i in row.indices { row[i] = Float(source[offset + i * tokenStride]) }
            }
            var best: Float = 0, sum: Float = 0
            var index: vDSP_Length = 0
            vDSP_maxvi(row, 1, &best, &index, vDSP_Length(row.count))
            vDSP_sve(row, 1, &sum, vDSP_Length(row.count))
            // The fp16 export can produce NaNs on an unsupported compute path.
            // Fail instead of inserting arbitrary vocabulary into the editor.
            guard best.isFinite, sum.isFinite else {
                throw DictationError("SenseVoice could not use the Neural Engine. Try again.")
            }
            ids.append(Int(index))
        }
        return ids
    }
}

#if os(macOS)
actor SenseVoiceDictationEngine: DictationEngine {
    static let shared = SenseVoiceDictationEngine()
    private var pipeline: SenseVoicePipeline?
    private var preparation: Task<SenseVoicePipeline, Error>?

    func prepare(allowDownload: Bool = true, progress: (@Sendable (Double) -> Void)? = nil) async throws {
        if pipeline != nil { return }
        if let preparation {
            let prepared = try await preparation.value
            try Task.checkCancellation()
            pipeline = prepared
            return
        }
        let operation = Task {
            let folder = try await SenseVoiceModelCache.prepare(allowDownload: allowDownload, progress: progress)
            try Task.checkCancellation()
            do {
                let result = try SenseVoicePipeline(folder: folder)
                try Task.checkCancellation()
                return result
            } catch is CancellationError { throw CancellationError() }
            catch { throw DictationError("SenseVoice could not be prepared. Try again in Settings.") }
        }
        preparation = operation
        defer { preparation = nil }
        pipeline = try await withTaskCancellationHandler {
            let result = try await operation.value
            try Task.checkCancellation()
            return result
        } onCancel: { operation.cancel() }
    }

    func transcribe(_ audio: DictationAudio, language: String) async throws -> String {
        try Task.checkCancellation()
        guard !audio.samples.isEmpty else { return "" }
        // Language is deliberately automatic, including Chinese/English switching.
        // Model acquisition belongs to Settings, never a held-key recording.
        guard preparation == nil else { throw DictationError("SenseVoice is preparing. Try again shortly.") }
        if pipeline == nil { try await prepare(allowDownload: false) }
        guard let pipeline else { throw DictationError("Prepare SenseVoice in Dictation Settings first.") }
        var parts: [String] = []
        for range in SenseVoiceDecoding.chunks(audio.samples) {
            try Task.checkCancellation()
            do { parts.append(try pipeline.transcribe(Array(audio.samples[range]))) }
            catch is CancellationError { throw CancellationError() }
            catch { throw DictationError("SenseVoice could not transcribe this recording. Try again.") }
        }
        try Task.checkCancellation()
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

#endif

/// All access is confined to the engine actor; Core ML models never cross into UI work.
final class SenseVoicePipeline: @unchecked Sendable {
    private let preprocessor: MLModel
    private let encoder: MLModel
    private let vocabulary: [String]

    init(folder: URL, encoderName: String = "SenseVoiceSmall.mlmodelc") throws {
        let cpu = MLModelConfiguration()
        cpu.computeUnits = .cpuOnly
        preprocessor = try MLModel(contentsOf: folder.appendingPathComponent("SenseVoicePreprocessor.mlmodelc"), configuration: cpu)
        let ane = MLModelConfiguration()
        ane.computeUnits = .cpuAndNeuralEngine // fp16 CPU/GPU execution is not numerically valid
        encoder = try MLModel(contentsOf: folder.appendingPathComponent(encoderName), configuration: ane)
        vocabulary = try JSONDecoder().decode([String].self, from: Data(contentsOf: folder.appendingPathComponent("vocab.json")))
        guard vocabulary.count == 25_055 else { throw DictationError("The SenseVoice model needs to be downloaded again.") }
    }

    func transcribe(_ samples: [Float]) throws -> String {
        let waveform = try MLMultiArray(shape: [1, NSNumber(value: samples.count)], dataType: .float32)
        let values = waveform.dataPointer.assumingMemoryBound(to: Float.self)
        for (i, value) in samples.enumerated() {
            guard value.isFinite else { throw DictationError("The recording contains invalid audio.") }
            values[i] = max(-1, min(1, value)) * 32_768
        }
        let front = try preprocessor.prediction(from: MLDictionaryFeatureProvider(dictionary: ["waveform": waveform]))
        guard let features = front.featureValue(for: "features")?.multiArrayValue,
              features.shape.count == 3, features.shape[0].intValue == 1, features.shape[2].intValue == 560, features.dataType == .float32 else {
            throw DictationError("SenseVoice could not process the recording.")
        }
        let frames = features.shape[1].intValue
        let bucket = try SenseVoiceDecoding.bucket(frames: frames)
        let speech = try MLMultiArray(shape: [1, NSNumber(value: bucket), 560], dataType: .float32)
        let target = speech.dataPointer.assumingMemoryBound(to: Float.self)
        memset(target, 0, bucket * 560 * MemoryLayout<Float>.size)
        let source = features.dataPointer.assumingMemoryBound(to: Float.self)
        for frame in 0..<frames {
            for column in 0..<560 {
                let offset = frame * features.strides[1].intValue + column * features.strides[2].intValue
                target[frame * 560 + column] = source[offset]
            }
        }
        func scalar(_ value: Int) throws -> MLMultiArray {
            let array = try MLMultiArray(shape: [1], dataType: .int32)
            array[0] = NSNumber(value: value)
            return array
        }
        try Task.checkCancellation()
        let output = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "speech": speech, "speech_lengths": scalar(frames), "language": scalar(0), "textnorm": scalar(15)
        ]))
        guard let logits = output.featureValue(for: "ctc_logits")?.multiArrayValue else {
            throw DictationError("SenseVoice returned an invalid result.")
        }
        return try SenseVoiceDecoding.text(ids: SenseVoiceDecoding.tokenIDs(logits: logits, frames: frames + 4,
                                                                         vocabularyCount: vocabulary.count), vocabulary: vocabulary)
    }
}
