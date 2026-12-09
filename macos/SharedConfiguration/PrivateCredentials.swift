import Foundation

/// JSON values preserve settings belonging to other platforms during a file sync.
indirect enum ProfileValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), array([ProfileValue]), object([String: ProfileValue]), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([ProfileValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: ProfileValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    static func wrap(_ value: Any) throws -> Self {
        if let data = value as? Data { return .object(["$data": .string(data.base64EncodedString())]) }
        if let list = value as? [Any] { return .array(try list.map(wrap)) }
        if let dict = value as? [String: Any] { return .object(try dict.mapValues(wrap)) }
        return try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed))
    }
    var property: Any {
        switch self {
        case .string(let v): return v
        case .number(let v): return v
        case .bool(let v): return v
        case .array(let v): return v.map(\.property)
        case .object(let v):
            if v.count == 1, case .string(let data) = v["$data"], let decoded = Data(base64Encoded: data) { return decoded }
            return v.mapValues(\.property)
        case .null: return NSNull()
        }
    }
}

/// Bundled service credentials are independent of the user profile cache.
enum PrivateCredentials {
    static var directory: URL? {
        #if os(macOS)
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("vvhisper", isDirectory: true)
        #else
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.vvhisper.ios")
        #endif
    }
    static var url: URL? { directory?.appendingPathComponent("user-profile.json") }
    static func document() -> PortableConfiguration? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? PortableConfiguration.decode(data)
    }
    static func save(_ document: PortableConfiguration) throws {
        guard let directory, let url else { throw ConfigurationError.storage }
        let data = try document.encoded()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if os(macOS)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #else
        try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        #endif
    }
    static func key(_ name: String) -> String? {
        let keys = document()?.credentials
        let saved: String?
        switch name {
        case "seed": saved = validKey(keys?.seedASR)
        case "gemini": saved = validKey(keys?.gemini)
        case "ark": saved = validKey(keys?.polishing)
        case "openai": saved = validKey(keys?.openAI)
        case "openrouter": saved = validKey(keys?.computerUse)
        default: return nil
        }
        if let saved { return saved }
        #if os(macOS)
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "credentials", withExtension: "json", subdirectory: "PrivateCredentials"),
              let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return nil }
        return validKey(values[name])
    }
    static func validKey(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 8192,
              !value.contains(where: { $0.isWhitespace }) else { return nil }
        return value
    }
    static func setKey(_ value: String?, role: ConfigurationSync.Role) throws {
        var doc = document() ?? PortableConfiguration(settings: .init())
        var keys = doc.credentials ?? .init()
        switch role {
        case .seedASR: keys.seedASR = value
        case .gemini: keys.gemini = value
        case .polishing: keys.polishing = value
        case .openAI: keys.openAI = value
        case .computerUse: keys.computerUse = value
        default: return
        }
        doc.credentials = keys; try save(doc)
    }
    static var platform: String {
        #if os(macOS)
        "macos"
        #else
        "ios"
        #endif
    }
    static func allowedPreference(_ key: String) -> Bool {
        let denied = ["dictationDictionary", "dictationPolish", "dictationSentencePunctuation", "dictationSeedAppID"]
        if denied.contains(key) { return false }
        return ["dictation", "button", "siriButton", "remote", "soundcoreDictationInput", "voiceInputGain.", "voiceReleaseBuffer.", "autoComputer", "computerUse", "agent", "firstGenerationIdleTimeout", "keyboardLayoutMode", "keyboardTypingLanguage"].contains { key.hasPrefix($0) }
            && !["peripheral", "bookmark", "history", "timing", "verified", "migration", "permission"].contains { key.lowercased().contains($0) }
    }
    static func profile(defaults: UserDefaults) throws -> String {
        var profile = document()?.profile ?? [:]
        var preferences: [String: ProfileValue] = [:]
        for (key, value) in defaults.dictionaryRepresentation() where allowedPreference(key) {
            preferences[key] = try ProfileValue.wrap(value)
        }
        profile[platform] = .object(preferences)
        #if os(macOS)
        if let data = defaults.data(forKey: "dictationDictionary"),
           let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            profile["dictionary"] = .array(entries.compactMap { ($0["word"] as? String).map(ProfileValue.string) })
        }
        #else
        if let directory {
            for name in ["keyboard-settings.json"] {
                if let data = try? Data(contentsOf: directory.appendingPathComponent(name)),
                   let value = try? JSONDecoder().decode(ProfileValue.self, from: data) { profile["ios.file." + name] = value }
            }
        }
        profile["snippets"] = try JSONDecoder().decode(ProfileValue.self, from: JSONEncoder().encode(SnippetStore.shared.load()))
        #endif
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(profile), as: UTF8.self)
    }
    static func applyProfile(_ value: String?, defaults: UserDefaults) throws {
        guard let value else { return }
        let incoming = try JSONDecoder().decode([String: ProfileValue].self, from: Data(value.utf8))
        var profile = document()?.profile ?? [:]
        profile.merge(incoming) { _, new in new }
        if case .array(let words) = profile["dictionary"] {
            guard words.count <= 10000, words.allSatisfy({ if case .string(let s) = $0 { return s.count <= 1024 }; return false }) else { throw ConfigurationError.invalidFile }
        }
        #if os(iOS)
        if let value = profile["ios.file.keyboard-settings.json"] {
            _ = try JSONDecoder().decode(KeyboardPreferences.self, from: JSONEncoder().encode(value))
        }
        if let value = profile["snippets"] {
            let records = try JSONDecoder().decode([Snippet].self, from: JSONEncoder().encode(value))
            var ids = Set<UUID>(), names = Set<String>()
            for record in records {
                try SnippetStore.validateAbbreviation(record.abbreviation)
                try SnippetStore.validateContent(record.content)
                guard ids.insert(record.id).inserted, names.insert(record.key).inserted else { throw ConfigurationError.invalidFile }
            }
        }
        #endif
        var doc = document() ?? PortableConfiguration(settings: .init())
        doc.profile = profile; try save(doc)
        if case .object(let preferences) = profile[platform] {
            for (key, value) in preferences where allowedPreference(key) && value != .null { defaults.set(value.property, forKey: key) }
        }
        #if os(macOS)
        if case .array(let words) = profile["dictionary"] {
            let entries = words.compactMap { word -> [String: String]? in
                guard case .string(let word) = word else { return nil }; return ["id": UUID().uuidString, "word": word]
            }
            defaults.set(try JSONSerialization.data(withJSONObject: entries), forKey: "dictationDictionary")
        }
        #else
        if let directory {
            for name in ["keyboard-settings.json"] {
                if let value = profile["ios.file." + name] {
                    let url = directory.appendingPathComponent(name)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
                }
            }
        }
        if let value = profile["snippets"] { try SnippetStore.shared.replaceProfile(JSONEncoder().encode(value)) }
        #endif
    }
    static var dictionaryWords: [String] {
        guard case .array(let values) = document()?.profile?["dictionary"] else { return [] }
        return values.compactMap { value in
            guard case .string(let word) = value else { return nil }
            let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
    }
    static var dictionaryContext: String? {
        guard case .array(let values) = document()?.profile?["dictionary"] else { return nil }
        let words = values.prefix(90).compactMap { value -> [String: String]? in
            guard case .string(let word) = value else { return nil }; return ["word": word]
        }
        guard !words.isEmpty, let data = try? JSONSerialization.data(withJSONObject: ["hotwords": words]) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
