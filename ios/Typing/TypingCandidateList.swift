/// The list shown by the strip, distinct from the engine's native page. Emoji,
/// spelling and corrections occupy display slots, but never consume Rime indices.
final class TypingCandidateList {
    typealias Candidate = PinyinCandidates.Candidate

    enum FirstPage {
        case english(words: [String], emoji: [String])
        case pinyin(choices: [Candidate], emoji: [String])
    }

    struct PageRequest {
        fileprivate let generation: Int
        let offset: Int
        let revision: Int
    }

    private(set) var choices: [Candidate] = []
    private(set) var hasMore = false
    private var generation = 0
    private var fetching = false
    private var nextOffset = 0

    func replace(with page: FirstPage, snapshot: PinyinEngine.Snapshot) {
        switch page {
        case let .english(words, emoji):
            choices = words.enumerated().map {
                Candidate(text: $0.element, identifier: "candidate.typing.\($0.offset)", action: .english($0.element))
            }
            // Emoji never own an English strip on their own. Keep the first
            // completion as well when there is one.
            if !words.isEmpty, !emoji.isEmpty {
                insertEmoji(emoji.prefix(words.count > 1 ? 1 : 2))
                choices = Array(choices.prefix(3))
            }
        case let .pinyin(candidates, emoji):
            choices = candidates
            insertEmoji(emoji[...])
        }
        generation &+= 1; fetching = false
        nextOffset = snapshot.candidateOffset + snapshot.candidates.count
        hasMore = !snapshot.isLastPage && !snapshot.input.isEmpty
    }

    private func insertEmoji(_ glyphs: ArraySlice<String>) {
        let emoji = glyphs.enumerated().map {
            Candidate(text: $0.element, identifier: "candidate.emoji.\($0.offset)", action: .english($0.element))
        }
        choices.insert(contentsOf: emoji, at: min(1, choices.count))
    }

    /// A hidden English header relinquishes its words, not the engine's cursor.
    func dismissWords() { choices = [] }

    func requestMore(revision: Int) -> PageRequest? {
        guard hasMore, !fetching else { return nil }
        fetching = true
        return PageRequest(generation: generation, offset: nextOffset, revision: revision)
    }

    /// A reply to an older render must not unlock the current fetch. A rejected
    /// reply to the current render *does* unlock it, without advancing the cursor.
    func append(_ batch: PinyinEngine.CandidateBatch?, for request: PageRequest, ifCurrentDestination: () -> Bool) -> Bool {
        guard request.generation == generation else { return false }
        fetching = false
        guard ifCurrentDestination(), let batch else { return false }
        choices += batch.texts.enumerated().map { index, text in
            let absolute = batch.offset + index
            return Candidate(text: text, identifier: "candidate.absolute.\(absolute)", action: .chooseAbsolute(absolute))
        }
        nextOffset = batch.offset + batch.texts.count
        hasMore = batch.hasMore && !batch.texts.isEmpty
        return true
    }
}
