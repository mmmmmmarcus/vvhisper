import Foundation

/// Explicit public schema. Never serialize a PortableConfiguration or defaults dictionary to iCloud.
struct PublicProfile: Codable, Equatable {
    var schemaVersion = 1
    var dictionary: [String] = []
    var snippets: [Snippet] = []
    var keyboard = KeyboardPreferences()
    var polish = true
    var punctuation = true
    var fastest: Bool? // Absent on legacy profiles and outside Fastest.

    func validate() throws {
        guard schemaVersion == 1, dictionary.count <= 10_000, dictionary.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 1024 }),
              snippets.count <= 10_000, Set(snippets.map(\.id)).count == snippets.count,
              Set(snippets.map(\.key)).count == snippets.count else { throw ConfigurationError.invalidFile }
        for snippet in snippets {
            try SnippetStore.validateAbbreviation(snippet.abbreviation)
            try SnippetStore.validateContent(snippet.content)
            guard snippet.content.utf8.count <= 100_000 else { throw ConfigurationError.invalidFile }
        }
        guard try JSONEncoder().encode(self).count <= 800_000 else { throw ConfigurationError.invalidFile }
    }
    static func capture() throws -> Self {
        let document = PrivateCredentials.document()
        if let url = PrivateCredentials.url, FileManager.default.fileExists(atPath: url.path), document == nil { throw ConfigurationError.invalidFile }
        let words: [String]
        if case .array(let values) = document?.profile?["dictionary"] {
            words = values.compactMap { if case .string(let word) = $0 { return word }; return nil }
        } else { words = [] }
        let voice = DictationPolishSettings.load()
        let value = Self(dictionary: words, snippets: try SnippetStore.shared.load(), keyboard: .load(),
                         polish: voice.enabled, punctuation: DictationOutputSettings.load().sentencePunctuation,
                         fastest: voice.mode == .fastest ? true : nil)
        try value.validate(); return value
    }
    func apply() throws {
        try validate()
        // Validate everything before touching local stores. Preserve legacy credentials in place.
        var document = PrivateCredentials.document() ?? PortableConfiguration(settings: .init())
        var profile = document.profile ?? [:]
        profile["dictionary"] = .array(dictionary.map(ProfileValue.string)); document.profile = profile
        try PrivateCredentials.save(document)
        try SnippetStore.shared.replaceProfile(JSONEncoder().encode(snippets))
        try keyboard.save()
        DictationPolishSettings(enabled: polish, fastest: fastest == true).save()
        DictationOutputSettings(sentencePunctuation: punctuation).save()
    }
    /// Three-way merge, with deletion represented by absence relative to the baseline.
    /// Conflicting edits never silently choose the most recent device clock.
    static func merge(base: Self, local: Self, remote: Self) throws -> Self {
        try base.validate(); try local.validate(); try remote.validate()
        func field<T: Equatable>(_ base: T, _ local: T, _ remote: T) throws -> T {
            if local == base { return remote }
            if remote == base || local == remote { return local }
            throw ConfigurationError.conflict
        }
        let b = Dictionary(uniqueKeysWithValues: base.snippets.map { ($0.id, $0) })
        let l = Dictionary(uniqueKeysWithValues: local.snippets.map { ($0.id, $0) })
        let r = Dictionary(uniqueKeysWithValues: remote.snippets.map { ($0.id, $0) })
        var snippets: [Snippet] = []
        for id in Set(b.keys).union(l.keys).union(r.keys).sorted(by: { $0.uuidString < $1.uuidString }) {
            if let record = try field(b[id], l[id], r[id]) { snippets.append(record) }
        }
        // Merge the two backwards-compatible fields as one slider selection.
        func mode(_ value: Self) -> DictationMode {
            DictationPolishSettings(enabled: value.polish, fastest: value.fastest == true).mode
        }
        let selection = try field(mode(base), mode(local), mode(remote))
        let merged = try Self(dictionary: field(base.dictionary, local.dictionary, remote.dictionary), snippets: snippets,
                              keyboard: field(base.keyboard, local.keyboard, remote.keyboard),
                              polish: selection == .polished,
                              punctuation: field(base.punctuation, local.punctuation, remote.punctuation),
                              fastest: selection == .fastest ? true : nil)
        try merged.validate(); return merged
    }
}
