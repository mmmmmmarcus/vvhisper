import Foundation

/// Whole Pinyin commits, not tokens harvested from surrounding document text.
/// Entries are in recency order, which also breaks ties between equal counts.
struct PersonalBigram: Codable {
    private struct Pair: Codable {
        let first: String
        let next: String
        let count: Int
    }
    private var pairs: [Pair] = []
    private(set) var resetToken = 0
    static let limit = 1024

    static func accepts(_ word: String) -> Bool {
        guard !word.isEmpty, word.utf8.count <= 48 else { return false }
        return word.unicodeScalars.allSatisfy {
            (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value)
                || (0x20000...0x2FA1F).contains($0.value)
        }
    }

    mutating func reset(to token: Int) {
        guard token > resetToken else { return }
        pairs.removeAll()
        resetToken = token
    }

    mutating func learn(_ first: String, _ next: String) {
        guard Self.accepts(first), Self.accepts(next) else { return }
        let index = pairs.firstIndex { $0.first == first && $0.next == next }
        let count = index.map { pairs.remove(at: $0).count } ?? 0
        pairs.insert(Pair(first: first, next: next, count: min(255, count + 1)), at: 0)
        if pairs.count > Self.limit { pairs.removeLast() }
    }

    func suggestions(after word: String) -> [String] {
        pairs.filter { $0.first == word && $0.count >= 2 && Self.accepts($0.next) }
            .sorted { $0.count > $1.count }.prefix(3).map(\.next)
    }
}

/// The extension's process container only. One queue orders reads, clears and
/// updates even when UIKit replaces the keyboard controller between holds.
final class PersonalBigramStore: @unchecked Sendable {
    static let shared = PersonalBigramStore(directory: FileManager.default.urls(
        for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("vvhisper-pairs", isDirectory: true))
    private let queue = DispatchQueue(label: "com.vvhisper.ios.word-pairs", qos: .utility)
    private let directory: URL?
    private var model: PersonalBigram?
    init(directory: URL?) { self.directory = directory }

    func update(resetToken: Int, previous: String? = nil, word: String? = nil,
                completion: (@MainActor @Sendable ([String]) -> Void)? = nil) {
        queue.async {
            let choices = self.process(resetToken, previous, word)
            if let completion { DispatchQueue.main.async { completion(choices) } }
        }
    }

    private func process(_ token: Int, _ previous: String?, _ word: String?) -> [String] {
        guard var folder = directory else { return [] }
        let file = folder.appendingPathComponent("pairs.json")
        do {
            if model == nil {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                var flags = URLResourceValues(); flags.isExcludedFromBackup = true
                try folder.setResourceValues(flags)
                do {
                    model = try JSONDecoder().decode(PersonalBigram.self, from: Data(contentsOf: file))
                } catch CocoaError.fileReadNoSuchFile { model = PersonalBigram() }
                catch is DecodingError {
                    guard token > 0 else { return [] }
                    model = PersonalBigram()
                }
            }
            guard var value = model else { return [] }
            let clearing = token > value.resetToken
            value.reset(to: token)
            if let previous, let word, !clearing, token == value.resetToken { value.learn(previous, word) }
            if clearing || (previous != nil && word != nil) {
                try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                model = value
            }
            return word.map { value.suggestions(after: $0) } ?? []
        } catch {
            // A locked or unavailable store is not an empty store. Retry on next use.
            model = nil
            return []
        }
    }
}
