import UIKit

/// English direct input with separately enabled, owned-word boundary correction.
@MainActor final class TypingAssistance {
    private let corrector: EnglishCorrection
    private(set) var word = ""
    private(set) var suggestions: [String] = []
    private var rejectedWord: String?
    private var suppressCandidates = false
    private var previousWord = ""
    private var expected: KeyboardTextDestination?
    private struct Echo {
        let start: KeyboardTextDestination
        let before: String
        let suffix: String
        func matches(_ now: KeyboardTextDestination) -> Bool {
            guard now != start, now.id == start.id, now.selection == start.selection, now.after == start.after else { return false }
            let observed = now.before ?? ""
            // Bounded proxies may expose less leading text after insertion.
            return observed.hasSuffix(suffix) && before.hasSuffix(observed)
        }
    }
    private var pending: Echo?
    private var ownedSpace = false
    private var automaticSpace = false
    private var undo: (original: String, replacement: String)?
    init(corrector: EnglishCorrection? = nil) { self.corrector = corrector ?? EnglishCorrection() }

    // A deliberately narrow set of useful continuations. Never read arbitrary
    // previous words from a host field to manufacture a nonempty strip.
    private static let continuations = ["thank": ["you"], "thanks": ["for", "again"], "good": ["morning", "night", "luck"],
        "see": ["you"], "talk": ["to", "soon"], "how": ["are", "about"], "looking": ["forward", "for"],
        "let": ["me", "us"], "let's": ["go", "meet"], "would": ["you", "like"], "have": ["a", "you", "to"],
        "on": ["the", "my"], "i": ["am", "will", "think"], "you": ["are", "can", "have"]]

    func clear() {
        word = ""; previousWord = ""; suggestions = []; expected = nil; pending = nil
        ownedSpace = false; automaticSpace = false; undo = nil; rejectedWord = nil; suppressCandidates = false
    }
    /// A symbol page owns the header, but its punctuation can still consume the
    /// separator just inserted by a candidate. Preserve only that receipt.
    func dismissWordsForSymbols() {
        // Keep ownership so a symbol-page punctuation tap can correct this word.
        suggestions = []; previousWord = ""; suppressCandidates = true
    }
    static func isProseField(_ proxy: UITextDocumentProxy) -> Bool {
        guard proxy.isSecureTextEntry != true,
              ![UIKeyboardType.URL, .emailAddress, .numberPad, .phonePad, .namePhonePad, .decimalPad, .asciiCapableNumberPad].contains(proxy.keyboardType ?? .default) else { return false }
        if let content = proxy.textContentType, [UITextContentType.password, .newPassword, .oneTimeCode, .emailAddress, .URL, .username, .creditCardNumber, .name, .givenName, .familyName, .nickname, .organizationName, .streetAddressLine1, .streetAddressLine2].contains(content) { return false }
        return true
    }
    private func available(_ proxy: UITextDocumentProxy) -> Bool {
        Self.isProseField(proxy) && proxy.selectedText?.isEmpty != false &&
            (proxy.documentContextBeforeInput != nil || proxy.documentContextAfterInput != nil || !proxy.hasText)
    }
    func observe(_ proxy: UITextDocumentProxy) {
        guard expected != nil || pending != nil else { return }
        guard available(proxy) else { clear(); return }
        let now = KeyboardTextDestination(proxy)
        if let pending {
            if pending.matches(now) { self.pending = nil; expected = now }
            else if now != pending.start { clear() }
        } else if now != expected { clear() }

    }
    private func rememberInsertion(_ text: String, from start: KeyboardTextDestination, in proxy: UITextDocumentProxy) {
        let now = KeyboardTextDestination(proxy)
        let echo = Echo(start: start, before: (start.before ?? "") + text, suffix: text)
        if echo.matches(now) { expected = now; pending = nil }
        else if now == start { expected = nil; pending = echo }
        else { clear() }
    }
    func displayWords(in proxy: UITextDocumentProxy, nextCase: EnglishLetterCase = .lowercase, hasEmoji: Bool = false) -> [String] {
        observe(proxy)
        guard let expected, !suppressCandidates else { return [] }
        if !word.isEmpty {
            guard expected.before?.hasSuffix(word) == true else { return [] }
            // Keep the owned word visible even when there is no dictionary alternative.
            return [word] + suggestions
        }
        return (Self.continuations[previousWord.lowercased()] ?? []).map { nextCase.apply(to: $0) }
    }
    private func updateSuggestions(_ proxy: UITextDocumentProxy, correction: Bool, uppercase: Bool) {
        suppressCandidates = false
        // These are explicit, tap-only candidates. Host flags control automatic
        // correction, underlines and inline prediction, not this suggestion strip.
        suggestions = correction ? corrector.alternatives(for: word, spelling: true,
            completion: true, uppercase: uppercase) : []
    }
    func insert(_ text: String, into proxy: UITextDocumentProxy, correction: Bool, spacing: Bool, uppercase: Bool = false, automaticCorrection: Bool = false) {
        observe(proxy)
        if pending != nil || expected == nil { clear() } // Never edit an unacknowledged token.
        guard available(proxy) else { clear(); proxy.insertText(text); return }
        // Keep automatic punctuation/spacing disabled when the host opts out.
        // Only candidate visibility and explicit selection are independent of it.
        let spacing = spacing && proxy.autocorrectionType != .no
        let start = KeyboardTextDestination(proxy), before = start.before ?? "", after = start.after ?? ""
        if spacing && automaticSpace && text == " " && before.hasSuffix(" ") { automaticSpace = false; return }
        let letter = text.count == 1 && text.first!.isASCII && text.first!.isLetter
        if letter || (text == "'" && !word.isEmpty) {
            var prefix = ""
            if word.isEmpty {
                let token = before.reversed().prefix { !$0.isWhitespace }
                if token.contains(where: { "@/_.#".contains($0) }) || before.last.map({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "'") }) == true ||
                    after.first.map({ $0.isLetter || $0.isNumber || "'_@/".contains($0) }) == true {
                    clear(); proxy.insertText(text); return
                }
                if spacing, before.last.map(Self.isHan) == true { prefix = " " }
            }
            rejectedWord = nil; undo = nil; previousWord = ""; ownedSpace = false; automaticSpace = false
            proxy.insertText(prefix + text); word += text
            guard word.count <= 32 else { clear(); return }
            updateSuggestions(proxy, correction: correction, uppercase: uppercase)
            rememberInsertion(prefix + text, from: start, in: proxy)
            return
        }
        let previous = word
        let punctuation = text.count == 1 && ".,!?;:".contains(text)
        let removeSpace = spacing && ownedSpace && (punctuation || text == "\n") && before.hasSuffix(" ")
        let addSpace = spacing && punctuation && (text != "." || ownedSpace) &&
            (before.last?.isLetter == true || ownedSpace) && after.isEmpty
        let insertion = text + (addSpace ? " " : "")
        if automaticCorrection, proxy.autocorrectionType != .no, !uppercase,
           (text == " " || punctuation), !previous.isEmpty, previous != rejectedWord,
           expected == start, before.hasSuffix(previous), after.isEmpty || after.first?.isWhitespace == true,
           let fixed = EnglishAutocorrection.replacement(for: previous, prefix: String(before.dropLast(previous.count))) {
            clear()
            guard replace(previous, with: fixed + insertion, from: start, in: proxy) else { return }
            undo = (previous, fixed + insertion)
            ownedSpace = spacing && (text == " " || addSpace); automaticSpace = addSpace
            if text == " " { previousWord = fixed }
            return
        }
        clear()
        if removeSpace {
            guard replace(" ", with: insertion, from: start, in: proxy) else { return }
        } else {
            proxy.insertText(insertion); rememberInsertion(insertion, from: start, in: proxy)
        }
        ownedSpace = spacing && (text == " " || addSpace); automaticSpace = addSpace
        if correction && text == " " && after.isEmpty { previousWord = previous }
    }
    @discardableResult func acceptEmoji(_ choice: String, in proxy: UITextDocumentProxy) -> Bool {
        observe(proxy)
        guard let start = expected, !word.isEmpty, EmojiCatalog.suggestions(for: [word]).contains(choice),
              replace(word, with: choice, from: start, in: proxy) else { return false }
        clear(); return true
    }
    @discardableResult func accept(_ choice: String, in proxy: UITextDocumentProxy, spacing: Bool,
                                    nextCase: EnglishLetterCase = .lowercase) -> Bool {
        observe(proxy)
        guard let start = expected else { return false }
        let original = word
        guard original.isEmpty ? displayWords(in: proxy, nextCase: nextCase).contains(choice) :
                (choice == original || suggestions.contains(choice)) else { return false }
        let suffix = spacing && (start.after ?? "").isEmpty ? " " : ""
        guard replace(original, with: choice + suffix, from: start, in: proxy) else { return false }
        word = ""; suggestions = []; previousWord = suffix.isEmpty ? "" : choice
        ownedSpace = !suffix.isEmpty; automaticSpace = ownedSpace
        undo = original.isEmpty || original == choice ? nil : (original, choice + suffix)
        // If there was already a separator, use it rather than inserting a
        // duplicate or leaving the next typed word glued to the accepted one.
        if spacing, start.after?.first == " ", let committed = expected {
            proxy.adjustTextPosition(byCharacterOffset: 1); clear()
            let moved = KeyboardTextDestination(proxy)
            if moved.id == committed.id, moved.selection == committed.selection,
               moved.before == (committed.before ?? "") + " ", (moved.after ?? "") == (committed.after ?? "").dropFirst() {
                expected = moved; automaticSpace = true // Do not claim deletion rights to the host's space.
            }
        }
        return true
    }
    func delete(in proxy: UITextDocumentProxy, correction: Bool = true) {
        observe(proxy)
        if let undo, let start = expected {
            guard replace(undo.replacement, with: undo.original, from: start, in: proxy) else { return }
            word = undo.original; rejectedWord = undo.original; suggestions = []; previousWord = ""; self.undo = nil; ownedSpace = false; automaticSpace = false
            return
        }
        let original = word, start = expected
        clear(); proxy.deleteBackward()
        let now = KeyboardTextDestination(proxy)
        guard let start, !original.isEmpty, now.id == start.id, now.after == start.after, now.selection == start.selection,
              String((start.before ?? "").dropLast()) == (now.before ?? "") else { return }
        word = String(original.dropLast()); expected = now
        updateSuggestions(proxy, correction: correction, uppercase: false)
    }
    /// The proxy has no range-replace API. Preserve the common prefix (a
    /// completion usually needs one insertion and zero deletes). Validate every
    /// observable intermediate position, including coalesced same-turn edits.
    private func replace(_ old: String, with new: String, from start: KeyboardTextDestination, in proxy: UITextDocumentProxy) -> Bool {
        guard available(proxy), KeyboardTextDestination(proxy) == start, (start.before ?? "").hasSuffix(old) else { clear(); return false }
        let shared = zip(old, new).prefix(while: { $0.0 == $0.1 }).count
        let insertion = String(new.dropFirst(shared)), deletes = old.count - shared
        var acknowledgedDeletes = 0
        let before = start.before ?? ""
        for sent in 0...deletes {
            let now = KeyboardTextDestination(proxy), observed = now.before ?? ""
            guard now.id == start.id, now.after == start.after, now.selection == start.selection,
                  let n = (acknowledgedDeletes...sent).first(where: { n in
                      let prefix = before.dropLast(n)
                      // A bounded window can reveal leading text as the caret
                      // moves back; the entire remaining visible prefix must match.
                      return observed == prefix || (observed.count == before.count && !prefix.isEmpty && observed.hasSuffix(prefix))
                  }) else { clear(); return false }
            acknowledgedDeletes = n
            if sent < deletes { proxy.deleteBackward() }
        }
        if !insertion.isEmpty { proxy.insertText(insertion) }
        let now = KeyboardTextDestination(proxy)
        expected = nil; pending = nil
        if now.id == start.id, now.after == start.after, now.selection == start.selection,
           (now.before ?? "") == String(before.dropLast(deletes)) + insertion { expected = now }
        else if now == start { pending = Echo(start: start, before: String(before.dropLast(deletes)) + insertion, suffix: new) }
        return true
    }
    static func isHan(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x3400...0x9fff).contains($0.value) || (0x20000...0x323af).contains($0.value) }
    }
}
