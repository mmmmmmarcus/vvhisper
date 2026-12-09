import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum MacConfiguration {
    static var didApply: (() -> Void)?
    static let sync: ConfigurationSync = {
        let value = ConfigurationSync(defaults: .standard, transfersCredentials: true, read: { role in
            switch role {
            case .seedASR: return PrivateCredentials.key("seed")
            case .gemini: return PrivateCredentials.key("gemini")
            case .polishing: return PrivateCredentials.key("ark")
            case .openAI: return PrivateCredentials.key("openai")
            case .computerUse: return PrivateCredentials.key("openrouter")
            case .profile: return try PrivateCredentials.profile(defaults: .standard)
            case .polishDictation: return String(DictationSettings.load().polishDictation)
            case .sentencePunctuation: return String(DictationSettings.load().sentencePunctuation)
            }
        }, write: { role, value in
            switch role {
            case .seedASR, .polishing, .gemini, .openAI, .computerUse: try PrivateCredentials.setKey(value, role: role)
            case .profile: try PrivateCredentials.applyProfile(value, defaults: .standard)
            case .polishDictation, .sentencePunctuation:
                guard let value, ["true", "false"].contains(value) else { throw ConfigurationError.storage }
                UserDefaults.standard.set(value == "true", forKey: role == .polishDictation ? "dictationPolish" : "dictationSentencePunctuation")
            }
        })
        value.didReplaceKeys = { roles in
            guard roles.contains(.seedASR) else { return }
            // Portable credentials contain API keys, not the old App ID/token pair.
            var settings = DictationSettings.load()
            settings.seedAppID = ""
            settings.save()
        }
        value.didApply = {
            DictationSettingsStore.shared.settings = DictationSettings.load()
            DictationSettingsStore.shared.refresh()
            didApply?()
        }
        return value
    }()
}

struct ConfigurationTransferSection: View {
    @ObservedObject private var sync = MacConfiguration.sync
    @State private var working = false
    @State private var message: String?
    var body: some View {
        Section("Sync and Transfer") {
            Text(sync.status).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Create Sync File…") { exportFile(link: true) }
                Button("Link Existing File…") { openFile(link: true) }
            }.disabled(working || sync.busy)
            if sync.enabled {
                HStack {
                    Button("Sync Now") { sync.refresh() }
                    Button("Disconnect File") { sync.disconnect() }
                }.disabled(working || sync.busy)
            }
            if sync.hasConflict {
                HStack {
                    Button("Keep This Device") { sync.refresh(resolution: .local) }
                    Button("Keep File Values") { sync.refresh(resolution: .file) }
                }.disabled(working || sync.busy)
            }
            Text("Choose a JSON profile in iCloud Drive to sync keys, dictionary and preferences. This file contains readable keys; keep it private.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Export JSON Profile…") { exportFile(link: false) }
                Button("Import JSON Profile…") { openFile(link: false) }
            }.disabled(working || sync.busy)
            if working { ProgressView().controlSize(.small) }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func password(creating: Bool) -> String? {
        return ""
    }
    private func exportFile(link: Bool) {
        guard let password = password(creating: true) else { return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = "vvhisper-config.json"; panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        working = true
        Task {
            defer { working = false }
            do {
                let document = try sync.document(includeKeys: true)
                try await Task.detached {
                    let data = try EncryptedConfiguration.seal(document, password: password)
                    try ConfigurationFile.write(data, to: url, expected: nil)
                }.value
                if link { try await sync.connect(url, password: password) }
                message = link ? "Profile file created and linked." : "Profile exported."
            } catch { message = safeError(error) }
        }
    }
    private func openFile(link: Bool) {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let password = password(creating: false) else { return }
        working = true
        Task {
            defer { working = false }
            do {
                if link {
                    try await sync.connect(url, password: password)
                    message = "File linked. Check the sync status for conflicts."
                } else {
                    let document = try await Task.detached {
                        try EncryptedConfiguration.open(ConfigurationFile.read(url), password: password)
                    }.value
                    let alert = NSAlert(); alert.messageText = "Import configuration?"
                    alert.informativeText = "Apply the included keys, dictionary and preferences? Missing values keep their current settings."
                    alert.addButton(withTitle: "Import"); alert.addButton(withTitle: "Cancel")
                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                    try sync.apply(document); sync.refresh(); message = "Configuration imported."
                }
            } catch { message = safeError(error) }
        }
    }
    private func safeError(_ error: Error) -> String {
        (error as? ConfigurationError)?.localizedDescription ?? "Couldn’t access the configuration file. Local settings are unchanged."
    }
}
