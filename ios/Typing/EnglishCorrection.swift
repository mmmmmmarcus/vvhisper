import UIKit

/// Bounded, offline checks; propose only close spellings. Nothing is learned,
/// logged or sent. Choosing a proposal in English mode is always explicit.
@MainActor final class EnglishCorrection {
    private let checker: UITextChecker
    private static let knownWords: Set<String> = {
        let url = Bundle.main.url(forResource: "Rime", withExtension: nil)?.appendingPathComponent("EnglishWords.txt")
        let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return Set(text.split(whereSeparator: \.isNewline).map(String.init))
            .union(["vvhisper", "codex", "figma", "openrouter"])
    }()
    // Unambiguous common slips also work when the system dictionary is absent.
    private static let slips = ["teh": "the", "adn": "and", "thier": "their", "recieve": "receive",
                                "becuase": "because", "definately": "definitely", "alot": "a lot"]
    init(checker: UITextChecker = UITextChecker()) { self.checker = checker }

    func suggestions(for word: String) -> [String] {
        guard (2...32).contains(word.count), word.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }),
              word == word.lowercased() || word == word.lowercased().capitalized else { return [] }
        let lower = word.lowercased()
        // The pronoun stays capitalized even mid-sentence. Keep other short words
        // and the all-caps acronym IM outside automatic spelling correction.
        if let fixed = EnglishAutocorrection.replacement(for: word, prefix: "") { return [fixed] }
        if lower == "im" { return ["I'm"] }
        guard word.count >= 3 else { return [] }
        guard !Self.knownWords.contains(lower), !PinyinSpelling.isComplete(lower) else { return [] }
        func matchCase(_ value: String) -> String {
            word.first?.isUppercase == true ? value.prefix(1).uppercased() + value.dropFirst() : value
        }
        if let fixed = Self.slips[lower] { return [matchCase(fixed)] }
        let range = NSRange(location: 0, length: word.utf16.count)
        guard checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: "en_US").location != NSNotFound else { return [] }
        let guesses = checker.guesses(forWordRange: range, in: word, language: "en_US") ?? []
        var seen: Set<String> = []
        return Array(guesses.filter {
            $0.count <= 40 && $0.split(separator: " ").count <= 2 &&
            $0.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "'" || $0 == " ") } &&
            Self.isClose(lower, $0.lowercased().replacingOccurrences(of: " ", with: "")) &&
            seen.insert($0.lowercased()).inserted
        }.prefix(2)).map(matchCase)
    }

    // Keep the first page useful even on devices without downloaded dictionaries.
    // This small ranking is a fallback, not user history or a learned lexicon.
    private static let frequent = """
        the that this thanks thank they there their these hello help here how have happy you your yes yesterday
        please people possible good going great morning meeting meet tomorrow today tonight time work world
        would with will want when what where which who could can call come for from friend fine about again
        after also and answer because before back been need next never one only our out really right sure
        should something sorry some send see she still start take talk then think together very welcome well
        were without wonderful
        """.split(whereSeparator: \.isWhitespace).map(String.init)
    private static let bundled = knownWords.sorted()

    func alternatives(for word: String, spelling: Bool, completion: Bool, uppercase: Bool) -> [String] {
        let lower = word.lowercased()
        guard !lower.isEmpty, lower.count <= 32,
              word == lower || word == lower.prefix(1).uppercased() + lower.dropFirst() || word == word.uppercased() else { return [] }
        let casing: EnglishLetterCase = uppercase || (word.count > 1 && word == word.uppercased()) ? .uppercase
            : word.first?.isUppercase == true ? .initialCapital : .lowercase
        var seen = Set([lower]), result: [String] = []
        func add(_ value: String) {
            guard seen.insert(value.lowercased()).inserted else { return }
            result.append(casing.apply(to: value))
        }
        // For a partial word, keep at least one slot for a completion. Many real
        // prefixes are also one edit away from unrelated dictionary entries.
        let guesses = spelling ? suggestions(for: word) : []
        let commonSlip = Self.slips[lower] != nil || lower == "im"
        if commonSlip, let first = guesses.first { add(first) }
        if completion {
            func addCompletions(_ words: [String]) {
                for entry in words {
                    guard result.count < 2 else { break }
                    guard entry.count <= 40, entry.lowercased().hasPrefix(lower),
                          entry.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }) else { continue }
                    add(entry)
                    if !commonSlip, let first = guesses.first, result.count == 1 { add(first) }
                }
            }
            addCompletions(Self.frequent)
            if result.count < 2 {
                let range = NSRange(location: 0, length: lower.utf16.count)
                addCompletions(checker.completions(forPartialWordRange: range, in: lower, language: "en_US") ?? [])
                addCompletions(Self.bundled)
            }
        }
        for guess in guesses where result.count < 2 { add(guess) }
        return result
    }

    /// One insertion, omission, substitution or adjacent transposition.
    static func isClose(_ source: String, _ target: String) -> Bool {
        let a = Array(source), b = Array(target)
        if a == b { return true }
        if a.count == b.count {
            let differences = a.indices.filter { a[$0] != b[$0] }
            if differences.count == 1 { return true }
            if differences.count == 2 {
                let i = differences[0], j = differences[1]
                return j == i + 1 && a[i] == b[j] && a[j] == b[i]
            }
            return false
        }
        let longer = a.count > b.count ? a : b, shorter = a.count > b.count ? b : a
        guard longer.count == shorter.count + 1 else { return false }
        var index = 0, skipped = false
        for character in longer {
            if index < shorter.count && character == shorter[index] { index += 1 }
            else if skipped { return false }
            else { skipped = true }
        }
        return index == shorter.count
    }
}
