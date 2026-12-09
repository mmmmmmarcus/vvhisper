import Foundation

@MainActor
enum MobileConfiguration {
    static let sync = ConfigurationSync(defaults: VoiceConfiguration.defaults, transfersCredentials: true, read: { role in
        switch role {
        case .seedASR: return PrivateCredentials.key("seed")
        case .gemini: return PrivateCredentials.key("gemini")
        case .polishing: return PrivateCredentials.key("ark")
        case .openAI: return PrivateCredentials.key("openai")
        case .computerUse: return PrivateCredentials.key("openrouter")
        case .profile: return try PrivateCredentials.profile(defaults: VoiceConfiguration.defaults)
        case .polishDictation: return String(DictationPolishSettings.load().enabled)
        case .sentencePunctuation: return String(DictationOutputSettings.load().sentencePunctuation)
        }
    }, write: { role, value in
        switch role {
        case .seedASR, .polishing, .gemini, .openAI, .computerUse: try PrivateCredentials.setKey(value, role: role)
        case .profile: try PrivateCredentials.applyProfile(value, defaults: VoiceConfiguration.defaults)
        case .polishDictation, .sentencePunctuation:
            guard let value, ["true", "false"].contains(value) else { throw ConfigurationError.storage }
            VoiceConfiguration.defaults.set(value == "true", forKey: role == .polishDictation ? "polishDictation" : DictationOutputSettings.punctuationKey)
        }
    })
}
