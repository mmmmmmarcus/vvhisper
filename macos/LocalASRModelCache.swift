import CryptoKit
import Foundation

/// Immutable, revision-pinned model artifacts. No audio or credentials leave the Mac.
struct LocalASRModelCache: Sendable {
    typealias Artifact = SenseVoiceModelCache.Artifact
    struct Manifest: Decodable, Sendable {
        let repository: String
        let revision: String
        let artifacts: [Artifact]
    }
    let model: AdditionalLocalModel
    let manifest: Manifest
    var artifacts: [Artifact] { manifest.artifacts }
    var revision: String { manifest.revision }

    init(_ model: AdditionalLocalModel) throws {
        self.model = model
        guard let url = Bundle.module.url(forResource: model.rawValue, withExtension: "json", subdirectory: "LocalASR") else {
            throw DictationError("The local model setup is missing. Reinstall vvhisper.")
        }
        manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
    }
    var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VibeRemote/LocalASR/\(model.rawValue)", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true)
    }
    var isInstalled: Bool { hasExpectedFiles(at: directory, artifacts: artifacts) }

    func hasExpectedFiles(at folder: URL, artifacts: [Artifact]) -> Bool {
        artifacts.allSatisfy { artifact in
            let file = folder.appendingPathComponent(artifact.path)
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true else { return false }
            return info.fileSize == artifact.bytes
        }
    }

    func validate(_ folder: URL, artifacts: [Artifact]) throws {
        guard hasExpectedFiles(at: folder, artifacts: artifacts) else {
            throw DictationError("Download local model in Dictation Settings first.")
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
                throw DictationError("The local model download is damaged. Download it again.")
            }
        }
    }

    func prepare(allowDownload: Bool, progress: (@Sendable (Double) -> Void)?) async throws -> URL {
        let destination = directory
        do {
            try validate(destination, artifacts: artifacts)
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
            let delegate = LocalASRDownloadProgress { bytes in
                progress?(min(0.99, Double(completed + min(bytes, artifact.bytes)) / Double(total)))
            }
            let url = URL(string: "https://huggingface.co/\(manifest.repository)/resolve/\(revision)/\(artifact.path)")!
            let (temporary, response) = try await session.download(for: URLRequest(url: url), delegate: delegate)
            defer { try? fm.removeItem(at: temporary) }
            guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
                throw DictationError("Couldn't download local model. Try again.")
            }
            try Task.checkCancellation()
            let target = stage.appendingPathComponent(artifact.path)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: temporary, to: target)
            finished += artifact.bytes
            progress?(min(0.99, Double(finished) / Double(total)))
        }
        try validate(stage, artifacts: artifacts)
        try Task.checkCancellation()
        // Only replace a broken generated cache after its complete replacement has
        // passed size and SHA-256 checks. An interrupted download is never installed.
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: stage, to: destination)
        progress?(1)
        return destination
    }

}
private final class LocalASRDownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let update: @Sendable (Int) -> Void
    init(update: @escaping @Sendable (Int) -> Void) { self.update = update }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        update(Int(clamping: totalBytesWritten))
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
