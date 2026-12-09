import XCTest
import UIKit
@testable import vvhisper

@MainActor final class TypingAssistanceTests: XCTestCase {
    private func type(_ text: String, with session: TypingAssistance, in proxy: TextViewProxy,
                      correction: Bool = true, spacing: Bool = true) {
        for c in text { session.insert(String(c), into: proxy, correction: correction, spacing: spacing) }
    }
    private func autoType(_ text: String, _ session: TypingAssistance, _ proxy: TextViewProxy, enabled: Bool = true) {
        for c in text { session.insert(String(c), into: proxy, correction: false, spacing: false, automaticCorrection: enabled) }
    }
    func testAutomaticBoundariesAndImmediateUndo() {
        for (source, target) in [("whats", "what's"), ("vuild", "build"), ("teh", "the"), ("recieve", "receive"), ("Vuild", "Build")] {
            for separator in [" ", ",", ".", "!", "?", ";", ":"] {
                let p=TextViewProxy("",selection:.init(location:0,length:0)), s=TypingAssistance()
                autoType(source+separator,s,p)
                XCTAssertEqual(p.editor.text,target+separator,source)
                s.delete(in:p)
                XCTAssertEqual(p.editor.text,source)
                autoType(" ",s,p)
                XCTAssertEqual(p.editor.text,source+" ","Undo must reject repeated correction")
            }
        }
    }
    func testAutomaticCorrectionPreservesLiteralAndUnownedText() {
        for word in ["build", "guild", "nooks", "cant", "ill", "id", "were", "well", "VUILD", "vvhisper", "xqzpt"] {
            let p=TextViewProxy("",selection:.init(location:0,length:0)),s=TypingAssistance()
            autoType(word+" ",s,p);XCTAssertEqual(p.editor.text,word+" ")
        }
        for prefix in ["contact ", "你好 ", "user@", "https://"] {
            let p=TextViewProxy(prefix,selection:.init(location:prefix.utf16.count,length:0)),s=TypingAssistance()
            autoType("Vuild ",s,p);XCTAssertEqual(p.editor.text,prefix+"Vuild ")
        }
        let p=TextViewProxy("vuild",selection:.init(location:5,length:0)),s=TypingAssistance()
        autoType(" ",s,p);XCTAssertEqual(p.editor.text,"vuild ")
    }
    func testAutomaticCorrectionSwitchHostOptOutAndCursorGuard() {
        for disabled in [true,false] {
            let p=TextViewProxy("",selection:.init(location:0,length:0)),s=TypingAssistance()
            if !disabled { p.autocorrectionType = .no }
            autoType("whats ",s,p,enabled:!disabled);XCTAssertEqual(p.editor.text,"whats ")
        }
        let p=TextViewProxy("",selection:.init(location:0,length:0)),s=TypingAssistance()
        autoType("vuild",s,p);p.editor.selectedRange=NSRange(location:2,length:0)
        autoType(" ",s,p);XCTAssertEqual(p.editor.text,"vu ild")
    }
    func testSymbolPaletteRetainsOwnedWordForPunctuation() {
        let p=TextViewProxy("",selection:.init(location:0,length:0)),s=TypingAssistance()
        autoType("whats",s,p);s.dismissWordsForSymbols();autoType("!",s,p)
        XCTAssertEqual(p.editor.text,"what's!")
    }
    func testAutomaticCorrectionDoesNotReplaceAfterFieldChange() {
        let p=TextViewProxy("",selection:.init(location:0,length:0)),s=TypingAssistance()
        autoType("vuild",s,p)
        let other=TextViewProxy("vuild",selection:.init(location:5,length:0))
        autoType(" ",s,other);XCTAssertEqual(other.editor.text,"vuild ")
        XCTAssertEqual(p.editor.text,"vuild")
    }
    func testIgnoringSuggestionsNeverRewritesAtABoundary() {
        let proxy = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        type("teh ", with: session, in: proxy)
        XCTAssertEqual(proxy.editor.text, "teh ")
        session.delete(in: proxy); XCTAssertEqual(proxy.editor.text, "teh")
        type(" ", with: session, in: proxy); XCTAssertEqual(proxy.editor.text, "teh ")
        type("recieve!", with: session, in: proxy); XCTAssertEqual(proxy.editor.text, "teh recieve! ")
        session.delete(in: proxy); XCTAssertEqual(proxy.editor.text, "teh recieve!")
    }
    func testExplicitContractionAndImmediateUndo() {
        for spelling in ["im", "Im"] {
            let proxy = TextViewProxy("hello ", selection: .init(location: 6, length: 0)), session = TypingAssistance()
            type(spelling, with: session, in: proxy)
            XCTAssertEqual(proxy.editor.text, "hello " + spelling)
            XCTAssertEqual(session.suggestions.first, "I'm")
            XCTAssertTrue(session.accept("I'm", in: proxy, spacing: true))
            XCTAssertEqual(proxy.editor.text, "hello I'm ")
            session.delete(in: proxy)
            XCTAssertEqual(proxy.editor.text, "hello " + spelling)
            type(" ", with: session, in: proxy)
            XCTAssertEqual(proxy.editor.text, "hello " + spelling + " ")
        }
        let proxy = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        type("im,", with: session, in: proxy)
        XCTAssertEqual(proxy.editor.text, "im, ")
        type("IM ", with: session, in: proxy)
        XCTAssertEqual(proxy.editor.text, "im, IM ")
        type("im ", with: session, in: proxy, correction: false)
        XCTAssertEqual(proxy.editor.text, "im, IM im ")
    }
    func testOneSlipAndMissingWordSpaceAreBounded() {
        for (a, b) in [("helllo", "hello"), ("helo", "hello"), ("desgin", "design"), ("wprld", "world")] {
            XCTAssertTrue(EnglishCorrection.isClose(a, b))
        }
        XCTAssertFalse(EnglishCorrection.isClose("vvhisper", "whisper"))
        XCTAssertFalse(EnglishCorrection.isClose("marcus", "marco"))
        let checker = CorrectionChecker()
        let corrector = EnglishCorrection(checker: checker)
        XCTAssertEqual(corrector.suggestions(for: "helloworld"), ["hello world"])
        let proxy = TextViewProxy("", selection: .init(location: 0, length: 0))
        let session = TypingAssistance(corrector: corrector)
        type("helloworld", with: session, in: proxy)
        XCTAssertTrue(session.accept("hello world", in: proxy, spacing: true))
        XCTAssertEqual(proxy.editor.text, "hello world ")
    }
    func testPunctuationSpacingAndExplicitSpaces() {
        let proxy = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        type("hello ,world!?\n", with: session, in: proxy)
        XCTAssertEqual(proxy.editor.text, "hello, world!?\n")
        type("hello,world", with: session, in: proxy, spacing: false)
        XCTAssertTrue(proxy.editor.text.hasSuffix("hello,world"))
        type(" hello, world", with: session, in: proxy)
        XCTAssertTrue(proxy.editor.text.hasSuffix(" hello, world"))
    }
    func testSelectingCorrectionAddsSpaceAndUndoIsImmediateOnly() {
        let proxy = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        type("teh", with: session, in: proxy)
        XCTAssertEqual(session.suggestions.first, "the")
        XCTAssertTrue(session.accept("the", in: proxy, spacing: true)); XCTAssertEqual(proxy.editor.text, "the ")
        type("a", with: session, in: proxy); session.delete(in: proxy)
        XCTAssertEqual(proxy.editor.text, "the ")
    }
    func testKnownTermsPinyinAcronymsAndMissingContextStayLiteral() {
        let proxy = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        let text = "vvhisper Figma API haode wozhidaole "
        type(text, with: session, in: proxy); XCTAssertEqual(proxy.editor.text, text)
        type("teh ", with: session, in: proxy, correction: false); XCTAssertTrue(proxy.editor.text.hasSuffix("teh "))
        type("tehx", with: session, in: proxy, correction: false)
        session.delete(in: proxy, correction: false)
        XCTAssertTrue(session.suggestions.isEmpty)
        proxy.hidesContext = true
        type("adn ", with: session, in: proxy); XCTAssertTrue(proxy.editor.text.hasSuffix("adn "))
    }
    func testEmailURLCodeAndMidWordNeverCorrect() {
        for prefix in ["name@", "https://", "some_", "x", "3"] {
            let proxy = TextViewProxy(prefix, selection: .init(location: prefix.utf16.count, length: 0)), session = TypingAssistance()
            type("teh ", with: session, in: proxy); XCTAssertEqual(proxy.editor.text, prefix + "teh ")
        }
        let domain = TextViewProxy("", selection: .init(location: 0, length: 0))
        type("example.com", with: TypingAssistance(), in: domain)
        XCTAssertEqual(domain.editor.text, "example.com")
        let proxy = TextViewProxy("after", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        type("teh ", with: session, in: proxy); XCTAssertEqual(proxy.editor.text, "teh after")
        for kind in [UIKeyboardType.emailAddress, .URL, .numberPad] {
            let field = TextViewProxy("", selection: .init(location: 0, length: 0)); field.keyboardType = kind
            type("teh,", with: TypingAssistance(), in: field); XCTAssertEqual(field.editor.text, "teh,")
        }
    }
    func testFieldAndCaretChangesDiscardUndoAndCandidates() {
        for move in [false, true] {
            let proxy = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
            type("teh ", with: session, in: proxy)
            if move { proxy.editor.selectedRange = .init(location: 0, length: 0) }
            else { proxy.documentIdentifier = UUID() }
            session.delete(in: proxy)
            XCTAssertEqual(proxy.editor.text, move ? "teh " : "teh")
            XCTAssertTrue(session.suggestions.isEmpty)
        }
    }
    func testDelayedProxyEditsNeverDeleteUnacknowledgedText() {
        let proxy = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        proxy.defersTextEdits = true
        type("teh ", with: session, in: proxy)
        XCTAssertEqual(proxy.backspaces, 0)
        proxy.flushTextEdits(); XCTAssertEqual(proxy.editor.text, "teh ")
    }
    func testNilEmptyProxyContextsAllowExplicitCorrectionAtStartAndEnd() {
        let proxy = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        proxy.nilAtEmptyContext = true
        type("teh", with: session, in: proxy)
        XCTAssertTrue(session.accept("the", in: proxy, spacing: true))
        XCTAssertEqual(proxy.editor.text, "the ")
        type("recieve", with: session, in: proxy)
        XCTAssertTrue(session.accept("receive", in: proxy, spacing: true))
        XCTAssertEqual(proxy.editor.text, "the receive ")
    }
    func testAlternativesAreRankedBoundedAndPreserveCase() {
        let checker = CorrectionChecker(), session = TypingAssistance(corrector: EnglishCorrection(checker: checker))
        for (raw, expected) in [("Hel", "Hello"), ("HEL", "HELLO"), ("xyq", "xyquux")] {
            session.clear()
            let proxy = TextViewProxy("", selection: .init(location: 0, length: 0))
            type(raw, with: session, in: proxy)
            let choices = session.displayWords(in: proxy)
            XCTAssertEqual(choices.first, raw); XCTAssertTrue(choices.contains(expected))
            XCTAssertLessThanOrEqual(choices.count, 3); XCTAssertEqual(Set(choices.map { $0.lowercased() }).count, choices.count)
            if raw == "xyq" { XCTAssertEqual(checker.lastLanguage, "en_US") }
        }
        let proxy = TextViewProxy("", selection: .init(location: 0, length: 0))
        type("zzzzzzz", with: session, in: proxy); XCTAssertEqual(session.displayWords(in: proxy), ["zzzzzzz"])
    }
    func testCompletionAndNextWordUseExactlyOneSeparator() {
        let session = TypingAssistance(), proxy = TextViewProxy("", selection: .init(location: 0, length: 0))
        type("hel", with: session, in: proxy)
        XCTAssertTrue(session.accept("hello", in: proxy, spacing: true)); XCTAssertEqual(proxy.backspaces, 0)
        type(" good ", with: session, in: proxy)
        XCTAssertEqual(proxy.editor.text, "hello good ")
        XCTAssertEqual(session.displayWords(in: proxy).first, "morning")
        XCTAssertTrue(session.accept("morning", in: proxy, spacing: true))
        type(",friend", with: session, in: proxy); XCTAssertEqual(proxy.editor.text, "hello good morning, friend")
        for (after, expected) in [(" world", "hello world"), (",", "hello,"), ("!", "hello!")] {
            let p = TextViewProxy(after, selection: .init(location: 0, length: 0)); session.clear()
            type("hel", with: session, in: p); XCTAssertTrue(session.accept("hello", in: p, spacing: true))
            XCTAssertEqual(p.editor.text, expected); XCTAssertEqual(p.backspaces, 0)
            if after.hasPrefix(" ") { type(" new ", with: session, in: p); XCTAssertEqual(p.editor.text, "hello new world") }
        }
    }
    func testSearchFieldsOfferTapOnlyWordsWhenAutomaticAssistanceIsDisabled() {
        for kind in [UIKeyboardType.default, .webSearch] {
            let p = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
            p.keyboardType = kind
            p.autocorrectionType = .no; p.spellCheckingType = .no; p.inlinePredictionType = .no
            type("hel", with: session, in: p)
            XCTAssertEqual(p.editor.text, "hel")
            XCTAssertTrue(session.displayWords(in: p).contains("hello"))
            XCTAssertTrue(session.accept("hello", in: p, spacing: false))
            XCTAssertEqual(p.editor.text, "hello")
            session.clear(); type(" teh,", with: session, in: p)
            XCTAssertEqual(p.editor.text, "hello teh,") // No automatic correction or spacing.
        }
    }
    func testHostAssistanceFlagsChangingDoNotRemoveExplicitCandidates() {
        let p = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        type("hel", with: session, in: p)
        p.autocorrectionType = .no; p.spellCheckingType = .no; p.inlinePredictionType = .no
        XCTAssertTrue(session.displayWords(in: p).contains("hello"))
        XCTAssertTrue(session.accept("hello", in: p, spacing: false))
        XCTAssertEqual(p.editor.text, "hello")
    }
    func testSearchFieldStillHonorsUserWordSuggestionsSetting() {
        let p = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        p.keyboardType = .webSearch; p.autocorrectionType = .no
        type("hel", with: session, in: p, correction: false)
        XCTAssertEqual(session.displayWords(in: p), ["hel"])
        XCTAssertFalse(session.accept("hello", in: p, spacing: false))
        XCTAssertEqual(p.editor.text, "hel")
    }

    func testStaleTapAndSensitiveTraitsDoNotEditOrOfferWords() {
        let mutations: [(TextViewProxy) -> Void] = [
            { $0.documentIdentifier = UUID() }, { $0.editor.selectedRange = .init(location: 1, length: 0) },
            { $0.editor.selectedRange = .init(location: 0, length: 1) },
            { $0.isSecureTextEntry = true }, { $0.textContentType = .oneTimeCode }, { $0.keyboardType = .emailAddress },
            { $0.keyboardType = .URL }, { $0.hidesContext = true }
        ]
        for mutate in mutations {
            let p = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
            type("teh", with: session, in: p); XCTAssertTrue(session.displayWords(in: p).contains("the"))
            mutate(p); XCTAssertFalse(session.accept("the", in: p, spacing: true))
            XCTAssertEqual(session.displayWords(in: p), []); XCTAssertEqual(p.editor.text, "teh"); XCTAssertEqual(p.backspaces, 0)
        }
    }
    func testDelayedEchoMakesWordEligibleOnlyAfterAcknowledgement() {
        let p = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        p.defersTextEdits = true
        for c in "hel" {
            type(String(c), with: session, in: p)
            XCTAssertTrue(session.displayWords(in: p).isEmpty)
            p.flushTextEdits(); session.observe(p)
        }
        XCTAssertTrue(session.displayWords(in: p).contains("hello")); XCTAssertTrue(session.accept("hello", in: p, spacing: true))
        p.flushTextEdits(); type(" ", with: session, in: p); p.flushTextEdits()
        XCTAssertEqual(p.editor.text, "hello ")
    }
    func testReplacementStopsIfHostMovesBetweenDeletes() {
        let p = TextViewProxy("keep ", selection: .init(location: 5, length: 0)), session = TypingAssistance()
        type("recieve", with: session, in: p)
        p.onDelete = { p.editor.selectedRange = .init(location: 0, length: 0) }
        XCTAssertFalse(session.accept("receive", in: p, spacing: true))
        XCTAssertEqual(p.backspaces, 1); XCTAssertEqual(p.editor.text, "keep reciev")
        XCTAssertEqual(session.displayWords(in: p), [])
    }
    func testCoalescedCorrectionDoesNotDuplicateWordOrSpace() {
        let p = TextViewProxy("", selection: .init(location: 0, length: 0)), session = TypingAssistance()
        type("teh", with: session, in: p)
        p.coalescesTurnOutput = true
        XCTAssertTrue(session.accept("the", in: p, spacing: true)); XCTAssertTrue(session.displayWords(in: p).isEmpty)
        p.flushTurnOutput(); type(" ", with: session, in: p); p.flushTurnOutput()
        XCTAssertEqual(p.editor.text, "the ")
    }
    func testTypingSettingsMigrateAndPersistIndependently() throws {
        var stored = try JSONDecoder().decode(KeyboardPreferences.self, from: Data("{}".utf8))
        XCTAssertTrue(stored.autoCorrectionEnabled); XCTAssertTrue(stored.smartSpacingEnabled)
        let page = TypingSettingsViewController(load: { stored }, save: { stored = $0 })
        page.loadViewIfNeeded()
        for row in 0...2 {
            let cell = page.tableView(page.tableView, cellForRowAt: .init(row: row, section: 0))
            let toggle = try XCTUnwrap(cell.accessoryView as? UISwitch)
            toggle.isOn = false; toggle.sendActions(for: .valueChanged)
        }
        XCTAssertFalse(stored.autoCorrectionEnabled); XCTAssertFalse(stored.smartSpacingEnabled); XCTAssertFalse(stored.automaticCorrectionEnabled)
        XCTAssertEqual(try JSONDecoder().decode(KeyboardPreferences.self, from: JSONEncoder().encode(stored)), stored)
        XCTAssertEqual(stored.hapticStrength, 0.45)
    }
}

private final class CorrectionChecker: UITextChecker {
    var lastLanguage: String?
    override func completions(forPartialWordRange range: NSRange, in string: String, language: String) -> [String]? {
        lastLanguage = language; return ["xyquux", "Xyquux", "xyq", "xyq with-space"]
    }
    override func rangeOfMisspelledWord(in stringToCheck: String, range: NSRange, startingAt startingOffset: Int, wrap wrapFlag: Bool, language: String) -> NSRange { range }
    override func guesses(forWordRange range: NSRange, in string: String, language: String) -> [String]? {
        string == "helloworld" ? ["hello world", "something unrelated"] : []
    }
}
