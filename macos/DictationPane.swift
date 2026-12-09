import AppKit
import AVFoundation
import CoreAudio
import SwiftUI

/// Settings › Dictation: whether Siri runs vvhisper's own dictation, which speech service
/// it uses. Cloud credentials are supplied by the private build.
@MainActor
final class DictationSettingsStore: ObservableObject {
    /// Settings and the menu edit one live value, so either surface cannot save a stale input.
    static let shared = DictationSettingsStore()
    @Published var settings = DictationSettings.load() {
        didSet {
            if settings != oldValue { settings.save() }
            if settings.provider != oldValue.provider { prepareCachedSenseVoice(); prepareCachedAdditionalModel() }
        }
    }
    @Published private(set) var microphone = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published private(set) var whisperProgress: Double?
    @Published private(set) var whisperError: String?
    @Published private(set) var whisperRevision = 0
    @Published private(set) var senseVoiceProgress: Double?
    @Published private(set) var senseVoiceReady = false
    @Published private(set) var senseVoiceError: String?
    @Published private(set) var senseVoiceCancelling = false
    private var senseVoiceTask: Task<Void, Never>?
    private var senseVoiceGeneration = UUID()
    @Published private(set) var localProgress: [AdditionalLocalModel: Double] = [:]
    @Published private(set) var localReady: Set<AdditionalLocalModel> = []
    @Published private(set) var localErrors: [AdditionalLocalModel: String] = [:]
    @Published private(set) var localCancelling: Set<AdditionalLocalModel> = []
    private var localTasks: [AdditionalLocalModel: Task<Void, Never>] = [:]
    private var localGenerations: [AdditionalLocalModel: UUID] = [:]

    private func prepareCachedAdditionalModel() {
        guard let model = settings.provider.additionalLocalModel,
              !localReady.contains(model), localTasks[model] == nil,
              localErrors[model] == nil,
              (try? LocalASRModelCache(model).isInstalled) == true else { return }
        prepareLocalModel(model, allowDownload: false)
    }

    func prepareLocalModel(_ model: AdditionalLocalModel, allowDownload: Bool = true) {
        guard localTasks[model] == nil else { return }
        let generation = UUID()
        localGenerations[model] = generation
        localProgress[model] = 0
        localErrors[model] = nil
        localCancelling.remove(model)
        localTasks[model] = Task {
            defer {
                localProgress[model] = nil
                localTasks[model] = nil
                localCancelling.remove(model)
            }
            do {
                try await model.engine.prepare(allowDownload: allowDownload) { fraction in
                    Task { @MainActor in
                        guard self.localGenerations[model] == generation, self.localTasks[model] != nil, !self.localCancelling.contains(model) else { return }
                        self.localProgress[model] = fraction
                    }
                }
                try Task.checkCancellation()
                localReady.insert(model)
            } catch {
                if !Task.isCancelled {
                    localErrors[model] = "Couldn't prepare the model. Try again."
                    DictationNoticePresenter.shared.show(.localModel)
                }
            }
        }
    }

    func cancelLocalModel(_ model: AdditionalLocalModel) {
        localCancelling.insert(model)
        localTasks[model]?.cancel()
    }

    /// The inputs the hotkey can record, kept current while the pane is open.
    @Published private(set) var microphones: [DictationAudioDevice.Microphone] = []
    /// What "Same as System" records right now.
    @Published private(set) var systemMicrophone: DictationAudioDevice.Microphone?
    private var deviceWatcher: AudioDeviceWatcher?

    var whisperInstalled: Bool {
        _ = whisperRevision
        return WhisperModelCatalog.installedFolder(for: settings.whisperModel) != nil
    }

    func refresh() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        whisperRevision += 1
        prepareCachedSenseVoice()
        prepareCachedAdditionalModel()
        refreshMicrophones()
    }

    func refreshMicrophones() {
        microphones = DictationAudioDevice.microphones()
        systemMicrophone = DictationAudioDevice.macMicrophone(choice: nil)
        if deviceWatcher == nil {
            deviceWatcher = AudioDeviceWatcher { [weak self] in
                MainActor.assumeIsolated { self?.refreshMicrophones() }
            }
        }
    }

    /// The picker's selection: a device UID, or "" for Same as System.
    var hotkeyMicrophoneUID: String {
        get { settings.hotkeyMicrophone?.uid ?? "" }
        set {
            guard !newValue.isEmpty else { settings.hotkeyMicrophone = nil; return }
            let name = microphones.first(where: { $0.uid == newValue })?.name ?? settings.hotkeyMicrophone?.name ?? ""
            settings.hotkeyMicrophone = DictationMicrophoneChoice(uid: newValue, name: name)
        }
    }

    func requestMicrophone() {
        if microphone == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                Task { @MainActor in self.refresh() }
            }
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    private func prepareCachedSenseVoice() {
        guard settings.provider == .senseVoice, SenseVoiceModelCache.isInstalled,
              !senseVoiceReady, senseVoiceProgress == nil, senseVoiceError == nil else { return }
        prepareSenseVoice(allowDownload: false)
    }

    func prepareSenseVoice(allowDownload: Bool = true) {
        guard senseVoiceTask == nil else { return }
        let generation = UUID()
        senseVoiceGeneration = generation
        senseVoiceProgress = 0
        senseVoiceError = nil
        senseVoiceCancelling = false
        senseVoiceTask = Task {
            defer {
                senseVoiceProgress = nil
                senseVoiceCancelling = false
                senseVoiceTask = nil
            }
            do {
                try await SenseVoiceDictationEngine.shared.prepare(allowDownload: allowDownload) { fraction in
                    Task { @MainActor in
                        guard self.senseVoiceGeneration == generation, self.senseVoiceProgress != nil,
                              !self.senseVoiceCancelling else { return }
                        self.senseVoiceProgress = fraction
                    }
                }
                try Task.checkCancellation()
                senseVoiceReady = true
            } catch {
                if !Task.isCancelled {
                    senseVoiceError = "Couldn't prepare SenseVoice. Try again."
                    DictationNoticePresenter.shared.show(.failure("Couldn't prepare SenseVoice. Try again in Settings."))
                }
            }
        }
    }

    func cancelSenseVoicePreparation() {
        senseVoiceCancelling = true
        senseVoiceTask?.cancel()
    }

    func downloadWhisperModel() {
        guard whisperProgress == nil else { return }
        let model = settings.whisperModel
        whisperProgress = 0
        whisperError = nil
        Task {
            do {
                try await WhisperKitDictationEngine.shared.prepare(model: model) { fraction in
                    Task { @MainActor in self.whisperProgress = fraction }
                }
            } catch {
                whisperError = error.localizedDescription
            }
            whisperProgress = nil
            whisperRevision += 1
        }
    }
}

/// Calls back on main whenever an audio device appears or goes away, or the system input
/// changes, so the hotkey's microphone list never shows a stale device.
final class AudioDeviceWatcher: @unchecked Sendable {
    private static let selectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice]
    private let block: AudioObjectPropertyListenerBlock

    init(onChange: @escaping @Sendable () -> Void) {
        block = { _, _ in onChange() }
        for selector in Self.selectors {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        }
    }

    deinit {
        for selector in Self.selectors {
            var address = Self.address(selector)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
}

struct DictationPane: View {
    @State private var geminiKey = ""
    @State private var geminiKeySaved = PrivateCredentials.key("gemini") != nil
    /// Read only: the profiles whose Siri is set to Dictation. The Siri button's own choice in
    /// Settings › Controls is the one switch (per profile), so this pane carries no second toggle.
    let profiles: [String]
    /// Every profile resolves Siri to Dictation, so naming them adds nothing.
    var everywhere = false
    @ObservedObject private var store = DictationSettingsStore.shared
    @ObservedObject private var soundcore = SoundcoreManager.shared

    /// The remote's voice comes straight from the voice helper; only the hotkey, which records
    /// the Mac's own microphone, needs Microphone access.
    private var needsMicrophone: Bool {
        store.microphone != .authorized && store.settings.hotkey != .none && !soundcore.useForHotkey
    }

    var body: some View {
        SettingsPane(title: "Dictation") {
            if needsMicrophone {
                Section {
                    if needsMicrophone {
                        SettingsRow(title: "Microphone Access", statusDot: .red) {
                            Button(store.microphone == .notDetermined ? "Allow…" : "Open Settings…",
                                   action: store.requestMicrophone)
                        }
                    }
                }
            }
            // The service and everything that belongs to it, in one group (2026-11-11).
            Section {
                SettingsRow(title: "Service") {
                    Picker("", selection: $store.settings.provider) {
                        ForEach(DictationProvider.selectable, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("settings.dictation.provider")
                }
                SettingsRow(title: "Language") {
                    if store.settings.provider == .seedASR {
                        // Seed's current stream/refinement paths use its default bilingual
                        // model. The shared single-language preference is for other engines.
                        Text("Chinese + English")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.dictation.bilingualLanguage")
                    } else if store.settings.provider == .senseVoice || store.settings.provider.additionalLocalModel != nil {
                        Text("Automatic").foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.dictation.senseVoiceLanguage")
                    } else {
                        Picker("", selection: $store.settings.language) {
                            ForEach(DictationLanguage.choices, id: \.id) { Text($0.title).tag($0.id) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityIdentifier("settings.dictation.language")
                    }
                }
                providerRows
                if store.settings.provider.supportsLocalStreaming {
                    SettingsRow(title: "Streaming Output", subtitle: "Show a live draft; finalize after release.") {
                        Toggle("", isOn: $store.settings.localStreaming)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .accessibilityIdentifier("settings.dictation.localStreaming")
                    }
                }
            } header: {
                Text("Service")
            }
            Section {
                Toggle("Sentence Punctuation", isOn: $store.settings.sentencePunctuation)
                    .accessibilityIdentifier("settings.dictation.sentencePunctuation")
            } footer: {
                Text("Add ending punctuation to a single short sentence. Longer or multi-sentence dictation keeps its punctuation.")
            }
            Section {
                Toggle("Polish Dictation", isOn: $store.settings.polishDictation)
                    .accessibilityIdentifier("settings.dictation.polish")
                SettingsRow(title: "Polishing Model") {
                    Picker("", selection: $store.settings.polishModel) {
                        ForEach(DictationPolishModel.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("settings.dictation.polishModel")
                }
                if store.settings.polishModel == .gemini {
                    VStack(alignment: .leading) {
                        Text("Gemini API Key")
                        HStack {
                        SecureField("API Key", text: $geminiKey)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Gemini API Key")
                            .accessibilityIdentifier("settings.dictation.geminiKey")
                        Button("Save") {
                            let key = geminiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                            do {
                                try PrivateCredentials.setKey(key, role: .gemini)
                                geminiKey = ""
                                geminiKeySaved = true
                            } catch { DictationNoticePresenter.shared.show(.polishing) }
                        }
                        .disabled(PrivateCredentials.validKey(geminiKey.trimmingCharacters(in: .whitespacesAndNewlines)) == nil)
                        }
                        Text(geminiKeySaved ? "Key saved" : "Add a Google AI Studio key")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .contain)
                }
            } footer: {
                Text("Correct grammar and spelling while preserving your meaning.")
            }
            Section {
                SettingsRow(title: "Hotkey") {
                    Picker("", selection: $store.settings.hotkey) {
                        ForEach(DictationHotkey.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("settings.dictation.hotkey")
                }
                SettingsRow(title: "Microphone") {
                    Picker("", selection: Binding(get: {
                        soundcore.useForHotkey ? "__soundcore__" : store.hotkeyMicrophoneUID
                    }, set: { value in
                        soundcore.useForHotkey = value == "__soundcore__"
                        if value != "__soundcore__" { store.hotkeyMicrophoneUID = value }
                    })) {
                        Text(systemMicrophoneTitle).tag("")
                        ForEach(store.microphones, id: \.uid) { Text($0.name).tag($0.uid) }
                        Text(soundcore.ready ? "Soundcore Work" : "Soundcore Work (Not Connected)").tag("__soundcore__")
                        if let missing = missingMicrophone {
                            Text("\(missing.name) (Not Connected)").tag(missing.uid)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("settings.dictation.hotkeyMicrophone")
                }
            } header: {
                Text("Voice Input")
            }
        }
        .onAppear(perform: store.refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refresh()
        }
    }

    private var systemMicrophoneTitle: String {
        store.systemMicrophone.map { "Same as System (\($0.name))" } ?? "Same as System"
    }

    /// A chosen microphone that is not plugged in or paired right now, kept selectable so the
    /// choice survives until it comes back.
    private var missingMicrophone: DictationMicrophoneChoice? {
        guard let choice = store.settings.hotkeyMicrophone,
              !store.microphones.contains(where: { $0.uid == choice.uid }) else { return nil }
        return choice
    }

    /// The chosen service's own settings, inside the Service group.
    @ViewBuilder private var providerRows: some View {
        switch store.settings.provider {
        case .apple:
            EmptyView()
        case .whisperKit:
            SettingsRow(title: "Model") {
                Picker("", selection: $store.settings.whisperModel) {
                    ForEach(WhisperModelCatalog.models, id: \.id) { Text($0.title).tag($0.id) }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow(title: "Download", subtitle: store.whisperError) {
                if let progress = store.whisperProgress {
                    ProgressView(value: progress)
                        .frame(width: 140)
                } else if store.whisperInstalled {
                    Text("Installed").foregroundStyle(.secondary)
                } else {
                    Button("Download", action: store.downloadWhisperModel)
                }
            }
        case .senseVoice:
            SettingsRow(title: "Model", subtitle: "Polishing uses the cloud when enabled.") {
                Text("SenseVoiceSmall (450 MB)").foregroundStyle(.secondary)
            }
            SettingsRow(title: "Local Model", subtitle: store.senseVoiceError) {
                if let progress = store.senseVoiceProgress {
                    if store.senseVoiceCancelling {
                        Text("Cancelling…").foregroundStyle(.secondary)
                    } else {
                        if progress >= 1 {
                            ProgressView().controlSize(.small)
                            Text("Preparing…").foregroundStyle(.secondary)
                        } else {
                            ProgressView(value: progress).frame(width: 140)
                        }
                        Button("Cancel", action: store.cancelSenseVoicePreparation)
                    }
                } else if store.senseVoiceReady {
                    Text("Ready").foregroundStyle(.secondary)
                } else {
                    Button(store.senseVoiceError == nil && SenseVoiceModelCache.isInstalled ? "Prepare" : "Download") {
                        store.prepareSenseVoice()
                    }
                    .accessibilityIdentifier("settings.dictation.prepareSenseVoice")
                }
            }
        case .qwen, .parakeet:
            if let model = store.settings.provider.additionalLocalModel {
                SettingsRow(title: "Model", subtitle: model.detail) {
                    Text("On Device").foregroundStyle(.secondary)
                }
                SettingsRow(title: "Local Model", subtitle: store.localErrors[model] ?? "Polishing uses the cloud when enabled.") {
                    if let progress = store.localProgress[model] {
                        if store.localCancelling.contains(model) {
                            Text("Cancelling…").foregroundStyle(.secondary)
                        } else {
                            if progress >= 1 {
                                ProgressView().controlSize(.small)
                                Text("Preparing…").foregroundStyle(.secondary)
                            } else {
                                ProgressView(value: progress).frame(width: 140)
                            }
                            Button("Cancel") { store.cancelLocalModel(model) }
                                .accessibilityIdentifier("settings.dictation.cancelLocalModel")
                        }
                    } else if store.localReady.contains(model) {
                        Text("Ready").foregroundStyle(.secondary)
                    } else {
                        Button((try? LocalASRModelCache(model).isInstalled) == true && store.localErrors[model] == nil ? "Prepare" : "Download") {
                            store.prepareLocalModel(model)
                        }
                        .accessibilityIdentifier("settings.dictation.prepareLocalModel")
                    }
                }
            }
        case .openAI:
            SettingsRow(title: "Model") {
                Picker("", selection: $store.settings.openAIModel) {
                    ForEach(modelChoices(OpenAIDictationEngine.models, keeping: store.settings.openAIModel), id: \.self) {
                        Text($0).tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        case .seedASR:
            SettingsRow(title: "Streaming Output") {
                Toggle("", isOn: $store.settings.seedStreaming)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            SettingsRow(title: "Remove Filler Words") {
                Toggle("", isOn: $store.settings.seedRemoveFillers)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            SettingsRow(title: "Use Text Before the Cursor") {
                Toggle("", isOn: $store.settings.seedEditorContext)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

        }
    }

    /// A saved model missing from the list (renamed, or set elsewhere) stays selectable.
    private func modelChoices(_ models: [String], keeping selected: String) -> [String] {
        models.contains(selected) ? models : models + [selected]
    }
}


/// Settings › Dictation › Dictionary: words dictation should get right. Each row is the word as it
/// should be written plus, optionally, the spellings recognizers produce instead. Edits save through
/// `DictationSettingsStore` like every other Dictation setting.
private struct DictionarySection: View {
    @Binding var entries: [DictationDictionaryEntry]
    let provider: DictationProvider

    var body: some View {
        Section {
            ForEach($entries) { $entry in
                HStack(spacing: SettingsMetrics.md) {
                    TextField("Word", text: $entry.word, prompt: Text("Word"))
                        .textFieldStyle(.roundedBorder)
                    Button {
                        entries.removeAll { $0.id == entry.id }
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(entry.word.isEmpty ? "word" : entry.word)")
                }
            }
            Button {
                entries.append(DictationDictionaryEntry(word: ""))
            } label: {
                Label("Add Word", systemImage: "plus")
            }
            .accessibilityIdentifier("settings.dictation.addWord")
        } header: {
            Text("Dictionary")
        }
    }
}

struct DictionaryPane: View {
    @ObservedObject private var store = DictationSettingsStore.shared
    var body: some View {
        SettingsPane(title: "Dictionary") {
            DictionarySection(entries: $store.settings.dictionary, provider: store.settings.provider)
        }
    }
}
