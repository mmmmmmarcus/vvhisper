import AVFoundation
import Foundation

/// Setup only. This app never activates an audio session or keeps an idle mic open.
@MainActor final class VoiceHost {
    static let shared = VoiceHost()
    var onChange: (() -> Void)?
    private(set) var status = "Preparing voice input."
    private(set) var enabled = false
    private(set) var enabling = false

    func enable() {
        guard !enabling else { return }
        do { try VoiceConfiguration.migrateHostConfiguration() }
        catch { enabled = false; status = error.localizedDescription; onChange?(); return }
        DiagnosticLog.record(.activationStarted)
        enabling = true
        enabled = false
        status = "Preparing voice input…"
        onChange?()
        AVAudioApplication.requestRecordPermission { granted in
            Task { @MainActor in
                VoiceConfiguration.defaults.set(granted, forKey: "voiceMicrophoneAllowed")
                await self.activate(granted: granted) { try await ServiceEnrollment.prepare() }
            }
        }
    }

    func activate(granted: Bool, prepare: () async throws -> Void) async {
        defer { enabling = false; onChange?() }
        enabled = false
        guard granted else { DiagnosticLog.record(.microphoneDenied); status = "Allow microphone access in Settings."; return }
        do {
            try await prepare()
            DiagnosticLog.record(.ready)
            enabled = true
            status = "Ready"
        } catch {
            DiagnosticLog.record(.activationFailed, failure: .classify(error))
            switch DictationFailureKind.classify(error) {
            case .auth: status = "Device authorization failed. Tap to retry."
            case .offline, .timeout: status = "Cannot connect. Check your network and tap to retry."
            case .quota: status = "Too many requests. Retry later."
            default: status = "Voice activation failed. Tap to retry."
            }
        }
    }
}
