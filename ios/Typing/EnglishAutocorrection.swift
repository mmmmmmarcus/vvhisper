import Foundation

/// Shared policy with Android: bounded one-edit candidates, frequency margin,
/// and QWERTY-neighbor substitutions. The bundled corpus never learns user text.
enum EnglishAutocorrection {
    static let frequencies: [String: Int] = {
        guard let url = Bundle.main.url(forResource: "EnglishFrequencies", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: Int].self, from: data) else { return [:] }
        return values
    }()
    static let fixes = ["whats":"what's", "thats":"that's", "dont":"don't", "isnt":"isn't", "didnt":"didn't",
        "doesnt":"doesn't", "havent":"haven't", "hasnt":"hasn't", "couldnt":"couldn't", "shouldnt":"shouldn't",
        "wouldnt":"wouldn't", "youre":"you're", "ive":"I've", "im":"I'm", "teh":"the", "adn":"and",
        "thier":"their", "recieve":"receive", "becuase":"because", "definately":"definitely"]
    static func replacement(for word: String, prefix: String, words: [String: Int] = frequencies) -> String? {
        let lower = word.lowercased()
        guard (2...32).contains(word.count), word.allSatisfy({ $0.isASCII && $0.isLetter }),
              word == lower || word == lower.capitalized else { return nil }
        let preceding = prefix.trimmingCharacters(in: .whitespaces)
        guard !preceding.unicodeScalars.suffix(32).contains(where: { $0.value > 127 }) else { return nil }
        let sentenceStart = preceding.isEmpty || preceding.last.map({ ".!?\n".contains($0) }) == true
        guard word == lower || sentenceStart else { return nil } // Protect mid-sentence names.
        func cased(_ value: String) -> String { word.first?.isUppercase == true ? value.prefix(1).uppercased() + value.dropFirst() : value }
        if let fixed = fixes[lower] { return cased(fixed) }
        guard lower.count >= 4, words[lower] == nil else { return nil }
        let letters = Array(lower), alphabet = Array("abcdefghijklmnopqrstuvwxyz")
        var candidates = Set<String>()
        func add(_ chars: [Character]) { let value = String(chars); if (words[value] ?? 0) >= 2000 { candidates.insert(value) } }
        for i in letters.indices {
            var removed = letters; removed.remove(at: i); add(removed)
            if i+1 < letters.count { var swapped = letters; swapped.swapAt(i, i+1); add(swapped) }
            for letter in alphabet where neighbors(letters[i], letter) { var changed = letters; changed[i] = letter; add(changed) }
        }
        for i in 0...letters.count { for letter in alphabet { var added = letters; added.insert(letter, at: i); add(added) } }
        let sorted = candidates.sorted { (words[$0] ?? 0) > (words[$1] ?? 0) }
        guard let best = sorted.first, sorted.count == 1 || words[best, default: 0] >= 4 * words[sorted[1], default: 0] else { return nil }
        return cased(best)
    }
    private static func neighbors(_ a: Character, _ b: Character) -> Bool {
        guard a != b else { return false }
        func point(_ c: Character) -> (Double, Double) {
            for (row, line) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
                if let i = Array(line).firstIndex(of: c) { return (Double(i) + [0, 0.25, 0.75][row], Double(row)) }
            }
            return (-100, -100)
        }
        let p=point(a), q=point(b)
        return abs(p.1-q.1) <= 1 && abs(p.0-q.0) <= 1
    }
}
