import AppKit
@preconcurrency import UserNotifications

/// Only app-authored text is shown here; provider bodies can contain private data.
struct DictationNotice: Equatable, Sendable {
    let title: String
    let message: String
    let code: String
    var accessibilityPermission = false

    static func failure(_ detail: String) -> Self {
        let text = detail.lowercased()
        if text.contains("local model") { return .localModel }
        if text.contains("sensevoice") { return .senseVoice }
        if text.contains("accessibility") {
            return .init(title: "Allow text insertion", message: "Allow vvhisper in Accessibility settings.", code: "DICT-ACCESS", accessibilityPermission: true)
        }
        if text.contains("microphone access") || text.contains("allow vvhisper to use the microphone") {
            return .init(title: "Allow microphone access", message: "Allow vvhisper in Microphone settings.", code: "DICT-MIC-PERMISSION")
        }
        if text.contains("no audio") || text.contains("microphone") || text.contains("recording") {
            return .init(title: "No microphone audio", message: "Check your microphone and try again.", code: "DICT-AUDIO")
        }
        if text.contains("key") || text.contains("401") || text.contains("403") || text.contains("unauthorized") || text.contains("authentication") {
            return .init(title: "Check your profile", message: "Import a profile with a working speech key.", code: "DICT-CREDENTIALS")
        }
        if text.contains("429") || text.contains("quota") || text.contains("balance") {
            return .init(title: "Speech limit reached", message: "Check your service balance or try later.", code: "DICT-SERVICE-LIMIT")
        }
        if text.contains("focus") || text.contains("cursor") || text.contains("input field") || text.contains("keyboard events") {
            return .init(title: "Text insertion stopped", message: "Click a text field and try again.", code: "DICT-INSERT")
        }
        return .init(title: "Dictation couldn’t finish", message: "Check your connection and try again.", code: "DICT-RECOGNITION")
    }

    static let localModel = Self(title: "Local model unavailable", message: "Open Dictation Settings to prepare the local model.", code: "DICT-LOCAL")
    static let senseVoice = Self(title: "SenseVoice unavailable", message: "Open Dictation Settings to prepare the local model.", code: "DICT-SENSEVOICE")
    static let noSpeech = Self(title: "No speech recognized", message: "Check your microphone and speak again.", code: "DICT-NO-SPEECH")
    static let polishing = Self(title: "Polishing unavailable", message: "Kept your words. Check your profile or connection.", code: "DICT-POLISH")
    static let helper = Self(title: "Helper setup failed", message: "Open Settings to repair the helper.", code: "HELPER-SETUP")
    static let audioSetup = Self(title: "Audio setup failed", message: "Open Settings to check the audio driver.", code: "AUDIO-SETUP")

    var notificationContent: UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = message
        content.threadIdentifier = "vvhisper.errors"
        content.userInfo = ["accessibilityPermission": accessibilityPermission, "microphonePermission": code == "DICT-MIC-PERMISSION"]
        return content
    }
}

/// Repeated failures should not produce a burst of banners.
struct DictationNoticeThrottle {
    private var lastShown: [String: TimeInterval] = [:]
    mutating func accept(_ code: String, at time: TimeInterval) -> Bool {
        if let previous = lastShown[code], time - previous < 30 { return false }
        lastShown = lastShown.filter { time - $0.value < 30 }
        lastShown[code] = time
        return true
    }
}

/// System-owned banners never activate an app window or steal the editor's focus.
@MainActor
final class DictationNoticePresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = DictationNoticePresenter()
    var openSettings: (() -> Void)?
    private lazy var center = UNUserNotificationCenter.current()
    private var delivery: Task<Void, Never>?
    private var pendingID: String?
    private var throttle = DictationNoticeThrottle()

    func configure() { center.delegate = self }

    /// Starting another hold cancels a pending notice, but keeps delivered messages in Notification Center.
    func dismiss() {
        delivery?.cancel()
        delivery = nil
        if let pendingID { center.removePendingNotificationRequests(withIdentifiers: [pendingID]) }
        pendingID = nil
    }

    func show(_ notice: DictationNotice) {
        guard throttle.accept(notice.code, at: ProcessInfo.processInfo.systemUptime) else { return }
        dismiss()
        configure()
        let id = "vvhisper.notice." + UUID().uuidString
        pendingID = id
        delivery = Task { [weak self] in
            guard let self else { return }
            defer { if pendingID == id { pendingID = nil; delivery = nil } }
            do {
                let allowed = try await center.requestAuthorization(options: [.alert])
                guard allowed, !Task.isCancelled, pendingID == id else { return }
                try await center.add(UNNotificationRequest(identifier: id, content: notice.notificationContent, trigger: nil))
                if Task.isCancelled || pendingID != id {
                    center.removePendingNotificationRequests(withIdentifiers: [id])
                    center.removeDeliveredNotifications(withIdentifiers: [id])
                }
            } catch {
                // Keep the existing in-app status; never expose provider text or show a custom fallback.
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let accessibility = response.notification.request.content.userInfo["accessibilityPermission"] as? Bool == true
        let microphone = response.notification.request.content.userInfo["microphonePermission"] as? Bool == true
        await MainActor.run {
            if accessibility || microphone,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + (accessibility ? "Privacy_Accessibility" : "Privacy_Microphone")) {
                NSWorkspace.shared.open(url)
            } else { self.openSettings?() }
        }
    }
}
