import Foundation

struct KeyboardPreferences: Codable, Equatable {
    var hapticStrength = 0.45
    var hapticSharpness = 0.7
    var mixedTypingEnabled = false
    var autoCorrectionEnabled = true
    var automaticCorrectionEnabled = true
    var smartSpacingEnabled = true
    /// Chinese: remember chosen words in the keyboard's local user dictionary.
    var pinyinLearningEnabled = true
    /// Chinese: accept z/zh, c/ch, s/sh, n/l, en/eng and in/ing for one another.
    var fuzzyPinyinEnabled = false
    /// Chinese: rank whole sentences with the bundled grammar model.
    var pinyinGrammarEnabled = true
    var voiceSessionMinutes = 15
    static let voiceSessionChoices = [1, 5, 10, 15, 30, 60]

    init(hapticStrength: Double = 0.45, hapticSharpness: Double = 0.7, mixedTypingEnabled: Bool = false, voiceSessionMinutes: Int = 15,
         autoCorrectionEnabled: Bool = true, smartSpacingEnabled: Bool = true, automaticCorrectionEnabled: Bool = true,
         pinyinLearningEnabled: Bool = true, fuzzyPinyinEnabled: Bool = false, pinyinGrammarEnabled: Bool = true) {
        self.pinyinLearningEnabled = pinyinLearningEnabled
        self.fuzzyPinyinEnabled = fuzzyPinyinEnabled
        self.pinyinGrammarEnabled = pinyinGrammarEnabled
        self.hapticStrength = Self.normalizedStrength(hapticStrength)
        self.hapticSharpness = Self.normalizedSharpness(hapticSharpness)
        self.mixedTypingEnabled = mixedTypingEnabled
        self.automaticCorrectionEnabled = automaticCorrectionEnabled
        self.autoCorrectionEnabled = autoCorrectionEnabled
        self.smartSpacingEnabled = smartSpacingEnabled
        self.voiceSessionMinutes = Self.normalizedSessionMinutes(voiceSessionMinutes)
    }

    private enum CodingKeys: String, CodingKey { case hapticStrength, hapticSharpness, mixedTypingEnabled, voiceSessionMinutes, autoCorrectionEnabled, smartSpacingEnabled, automaticCorrectionEnabled, pinyinLearningEnabled, fuzzyPinyinEnabled, pinyinGrammarEnabled }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        hapticStrength = Self.normalizedStrength(try values.decodeIfPresent(Double.self, forKey: .hapticStrength) ?? 0.45)
        hapticSharpness = Self.normalizedSharpness(try values.decodeIfPresent(Double.self, forKey: .hapticSharpness) ?? 0.7)
        // Existing installations have only hapticStrength. Never opt them into an experiment.
        mixedTypingEnabled = try values.decodeIfPresent(Bool.self, forKey: .mixedTypingEnabled) ?? false
        automaticCorrectionEnabled = try values.decodeIfPresent(Bool.self, forKey: .automaticCorrectionEnabled) ?? true
        autoCorrectionEnabled = try values.decodeIfPresent(Bool.self, forKey: .autoCorrectionEnabled) ?? true
        smartSpacingEnabled = try values.decodeIfPresent(Bool.self, forKey: .smartSpacingEnabled) ?? true
        pinyinLearningEnabled = try values.decodeIfPresent(Bool.self, forKey: .pinyinLearningEnabled) ?? true
        fuzzyPinyinEnabled = try values.decodeIfPresent(Bool.self, forKey: .fuzzyPinyinEnabled) ?? false
        pinyinGrammarEnabled = try values.decodeIfPresent(Bool.self, forKey: .pinyinGrammarEnabled) ?? true
        voiceSessionMinutes = Self.normalizedSessionMinutes(try values.decodeIfPresent(Int.self, forKey: .voiceSessionMinutes) ?? 15)
    }

    static func normalizedSessionMinutes(_ value: Int) -> Int {
        voiceSessionChoices.contains(value) ? value : 15
    }
    var voiceSessionTitle: String { "\(voiceSessionMinutes) \(voiceSessionMinutes == 1 ? "minute" : "minutes")" }

    static func normalizedStrength(_ value: Double) -> Double {
        guard value.isFinite else { return 0.45 }
        return (min(1, max(0, value)) * 100).rounded() / 100
    }
    static func normalizedSharpness(_ value: Double) -> Double {
        guard value.isFinite else { return 0.7 }
        return (min(1, max(0, value)) * 100).rounded() / 100
    }

    static func load() -> KeyboardPreferences {
        var settings = VoiceIPC.read("keyboard-settings.json", as: Self.self) ?? Self()
        settings.hapticStrength = normalizedStrength(settings.hapticStrength)
        settings.hapticSharpness = normalizedSharpness(settings.hapticSharpness)
        settings.voiceSessionMinutes = normalizedSessionMinutes(settings.voiceSessionMinutes)
        return settings
    }

    /// A device-local request to erase learned Chinese words. Kept out of the
    /// exported preferences so importing a profile never clears another device.
    struct LearningReset: Codable, Equatable { var token = 0 }
    static func learningResetToken() -> Int { VoiceIPC.read("typing-learning-reset.json", as: LearningReset.self)?.token ?? 0 }
    static func requestLearningReset() throws {
        try VoiceIPC.write(LearningReset(token: learningResetToken() + 1), to: "typing-learning-reset.json")
    }

    func save() throws {
        var settings = self
        settings.hapticStrength = Self.normalizedStrength(hapticStrength)
        settings.hapticSharpness = Self.normalizedSharpness(hapticSharpness)
        settings.voiceSessionMinutes = Self.normalizedSessionMinutes(voiceSessionMinutes)
        try VoiceIPC.write(settings, to: "keyboard-settings.json")
    }
}
