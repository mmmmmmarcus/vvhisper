/// The menu's order is presentation only; rendering, selection and refresh all
/// resolve the same row identity. Raw values are existing accessibility IDs
/// (for parameter rows, the slider's ID), not titles or persisted settings.
enum SettingsRow: String, CaseIterable {
    case voiceStatus = "voice-status"
    case polishing = "settings.polishing"
    case sentencePunctuation = "settings.sentence-punctuation"
    case syncTransfer = "settings.sync-transfer"
    case tryKeyboard = "settings.try-keyboard"
    case keyboardSettings = "settings.keyboard-settings"
    case typingAssistance = "settings.typing-assistance"
    case snippets = "settings.snippets"
    case keyboardDimensions = "settings.keyboard-dimensions"
    case strength = "keyboard.haptic-strength"
    case sharpness = "keyboard.haptic-sharpness"
    case testTap = "settings.test-haptic"
    case mixedTyping = "settings.mixed-typing"
    case timingSummary = "settings.dictation-timing"
    case copyTiming = "settings.copy-dictation-timing"
}

enum SettingsSection: CaseIterable {
    case voiceInput, keyboard, haptics, experimental, dictationTiming

    var rows: [SettingsRow] {
        switch self {
        case .voiceInput: [.voiceStatus, .polishing, .sentencePunctuation, .syncTransfer]
        case .keyboard: [.tryKeyboard, .keyboardSettings, .typingAssistance, .snippets, .keyboardDimensions]
        case .haptics: [.strength, .sharpness, .testTap]
        case .experimental: [.mixedTyping]
        case .dictationTiming: [.timingSummary, .copyTiming]
        }
    }
}
