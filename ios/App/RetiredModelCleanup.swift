import Foundation

/// Upgrade-only removal of retired downloads. Never starts a download or touches profiles/history.
@MainActor final class RetiredModelCleanup: NSObject, URLSessionDelegate {
    static let shared = RetiredModelCleanup()
    static let sessionIdentifier = "com.vvhisper.ios.sensevoice.background.v1"
    private var session: URLSession?
    private var finished = false
    private var completions: [() -> Void] = []

    func start() {
        VoiceConfiguration.defaults.removeObject(forKey: "dictationRecognitionModel")
        if finished { purge(); return }
        guard session == nil else { return }
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.sharedContainerIdentifier = VoiceIPC.group
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        session?.invalidateAndCancel()
    }
    func handleBackgroundEvents(_ identifier: String, completion: @escaping () -> Void) {
        guard identifier == Self.sessionIdentifier else { completion(); return }
        guard !finished else { completion(); return }
        completions.append(completion); start()
    }
    nonisolated func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) {
        Task { @MainActor in
            self.finished = true; self.session = nil
            self.purge()
            let callbacks = self.completions; self.completions.removeAll()
            callbacks.forEach { $0() }
        }
    }
    private func purge() {
        let roots = [VoiceIPC.root, FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first].compactMap { $0 }
        Task.detached(priority: .utility) {
            for root in roots { Self.removeArtifacts(in: root) }
        }
    }
    nonisolated static func removeArtifacts(in root: URL) {
        for name in ["SenseVoice-int8", "sensevoice-result.json"] {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }
}
