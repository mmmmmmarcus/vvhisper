/// Row identity is independent of position and display text. Raw values preserve
/// the existing accessibility IDs, including the control IDs for parameter rows.
enum SettingsRow: String, CaseIterable {
    case typingAssistance = "settings.typing-assistance"
    case snippets = "settings.snippets"
    case haptics = "settings.haptics"
    case dictation = "settings.dictation"
    case setup = "settings.keyboard-setup"
    case syncTransfer = "settings.sync-transfer"
    case diagnostics = "settings.diagnostics"
    case englishSuggestions = "typing.auto-correction"
    case smartSpacing = "typing.smart-spacing"
    case mixedTyping = "settings.mixed-typing"
    case strength = "keyboard.haptic-strength"
    case sharpness = "keyboard.haptic-sharpness"
    case testTap = "settings.test-haptic"
    case voiceStatus = "voice-status"
    case polishing = "settings.polishing"
    case sentencePunctuation = "settings.sentence-punctuation"
    case keyboardSettings = "settings.keyboard-settings"
    case tryKeyboard = "settings.try-keyboard"
    case keyboardDimensions = "settings.keyboard-dimensions"
    case timingSummary = "settings.dictation-timing"
    case copyTiming = "settings.copy-dictation-timing"
}

struct SettingsSection {
    let header: String?
    let footer: String?
    let rows: [SettingsRow]

    init(_ header: String? = nil, _ rows: [SettingsRow], footer: String? = nil) {
        self.header = header; self.rows = rows; self.footer = footer
    }
}

enum SettingsPage: String, CaseIterable {
    case home = "vvhisper", typing = "Typing", haptics = "Haptics", dictation = "Dictation"
    case setup = "Keyboard Setup", diagnostics = "Diagnostics"

    var sections: [SettingsSection] {
        switch self {
        case .home: [SettingsSection("Keyboard", [.typingAssistance, .snippets, .haptics]),
                     SettingsSection("Voice", [.dictation]),
                     SettingsSection("Tools", [.setup, .syncTransfer, .diagnostics])]
        case .typing: [SettingsSection(nil, [.englishSuggestions, .smartSpacing]),
                       SettingsSection("Chinese Input", [.mixedTyping])]
        case .haptics: [SettingsSection(nil, [.strength, .sharpness, .testTap])]
        case .dictation: [SettingsSection(nil, [.voiceStatus]),
                          SettingsSection(nil, [.sentencePunctuation, .polishing])]
        case .setup: [SettingsSection(nil, [.keyboardSettings, .tryKeyboard], footer:
            "Add vvhisper in Settings → General → Keyboard → Keyboards. Basic typing doesn’t need Full Access. Allow Full Access for features that use it; microphone access is a separate permission.")]
        case .diagnostics: [SettingsSection(nil, [.keyboardDimensions]),
                            SettingsSection("Dictation Timing", [.timingSummary, .copyTiming], footer:
                                "Copies timing and outcomes, not dictated text or keys.")]
        }
    }
}
