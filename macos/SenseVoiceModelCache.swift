import CryptoKit
import Foundation

/// Immutable, revision-pinned model artifacts. No audio or credentials leave the Mac.
enum SenseVoiceModelCache {
    struct Artifact: Codable, Sendable {
        let path: String
        let bytes: Int
        let sha256: String
    }
    static let revision = "74bdbe74b2258f25b5400db72f6cbfbef7c74ded"
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VibeRemote/SenseVoiceSmall", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true)
    }
    static var isInstalled: Bool { hasExpectedFiles(at: directory) }

    static func hasExpectedFiles(at folder: URL, artifacts: [Artifact] = artifacts) -> Bool {
        artifacts.allSatisfy { artifact in
            let file = folder.appendingPathComponent(artifact.path)
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true else { return false }
            return info.fileSize == artifact.bytes
        }
    }

    static func validate(_ folder: URL, artifacts: [Artifact] = artifacts) throws {
        guard hasExpectedFiles(at: folder, artifacts: artifacts) else {
            throw DictationError("Download SenseVoice in Dictation Settings first.")
        }
        for artifact in artifacts {
            try Task.checkCancellation()
            let file = try FileHandle(forReadingFrom: folder.appendingPathComponent(artifact.path))
            defer { try? file.close() }
            var hash = SHA256()
            while let data = try file.read(upToCount: 1_048_576), !data.isEmpty {
                try Task.checkCancellation()
                hash.update(data: data)
            }
            let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
            guard actual == artifact.sha256 else {
                throw DictationError("The SenseVoice download is damaged. Download it again.")
            }
        }
    }

    static func prepare(allowDownload: Bool, progress: (@Sendable (Double) -> Void)?) async throws -> URL {
        let destination = directory
        do {
            try validate(destination)
            progress?(1)
            return destination
        } catch is CancellationError { throw CancellationError() }
        catch {
            guard allowDownload else { throw error }
        }
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let stage = parent.appendingPathComponent(".download-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 3_600
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let total = artifacts.reduce(0) { $0 + $1.bytes }
        var finished = 0
        for artifact in artifacts {
            try Task.checkCancellation()
            let completed = finished
            let delegate = SenseVoiceDownloadProgress { bytes in
                progress?(min(0.99, Double(completed + min(bytes, artifact.bytes)) / Double(total)))
            }
            let url = URL(string: "https://huggingface.co/FluidInference/sensevoice-small-coreml/resolve/\(revision)/\(artifact.path)")!
            let (temporary, response) = try await session.download(for: URLRequest(url: url), delegate: delegate)
            defer { try? fm.removeItem(at: temporary) }
            guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
                throw DictationError("Couldn't download SenseVoice. Try again.")
            }
            try Task.checkCancellation()
            let target = stage.appendingPathComponent(artifact.path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: temporary, to: target)
            finished += artifact.bytes
            progress?(min(0.99, Double(finished) / Double(total)))
        }
        try validate(stage)
        try Task.checkCancellation()
        // Only replace a broken generated cache after its complete replacement has
        // passed size and SHA-256 checks. An interrupted download is never installed.
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: stage, to: destination)
        progress?(1)
        return destination
    }

    static let artifacts: [Artifact] = [
        .init(path: "SenseVoicePreprocessor.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "5bdb0b132e48c7e852ec18eeba7e217b6cb7153e6a939ce76b5ed17242e956dd"),
        .init(path: "SenseVoicePreprocessor.mlmodelc/coremldata.bin", bytes: 330, sha256: "e64cc73b2a9b01bad799a23874bc20dba3cf3342c23e3f60012c3e884f682944"),
        .init(path: "SenseVoicePreprocessor.mlmodelc/model.mil", bytes: 15008, sha256: "1b9b18be0a35b11165269b1ca071a30af736deb314d8bd82d9540c769137a70e"),
        .init(path: "SenseVoicePreprocessor.mlmodelc/weights/weight.bin", bytes: 3037504, sha256: "69c630a115da5e4db36ec41662f0b776c0ef33ec6776d86f8cdaaba022518396"),
        .init(path: "SenseVoiceSmall.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "2dd2919d1ef534ecd4d0c9843dea078b0ad337e0918e692d9811cb16a31fb02b"),
        .init(path: "SenseVoiceSmall.mlmodelc/coremldata.bin", bytes: 436, sha256: "8af6326236369150e5540e15996877a71b281e98cb9ede6b646c2f4b3d9be88c"),
        .init(path: "SenseVoiceSmall.mlmodelc/model.mil", bytes: 1003095, sha256: "c53547bea5b26f36f603a0ef4bda5b47b72a409bf9fd9eafae1d21cfbd51aedf"),
        .init(path: "SenseVoiceSmall.mlmodelc/weights/weight.bin", bytes: 468060094, sha256: "f435f29513464bcda175e449fd72e28ef5183b963f116394a38eadbbc12ca694"),
        .init(path: "vocab.json", bytes: 352064, sha256: "a2594fc1474e78973149cba8cd1f603ebed8c39c7decb470631f66e70ce58e97"),
    ]
}

private final class SenseVoiceDownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let update: @Sendable (Int) -> Void
    init(update: @escaping @Sendable (Int) -> Void) { self.update = update }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        update(Int(clamping: totalBytesWritten))
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
