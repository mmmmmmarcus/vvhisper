import XCTest
import UIKit
@testable import vvhisper

@MainActor
final class KeyboardLanguageTests: XCTestCase {
    private func controls(in view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + controls(in: $0) }
    }
    private func control(_ id: String, in keyboard: KeyboardViewController) -> UIView? {
        controls(in: keyboard.view).first { $0.accessibilityIdentifier == id }
    }
    private func tap(_ value: String, in keyboard: KeyboardViewController) throws {
        let key = try XCTUnwrap(control("keyboard.key.\(value)", in: keyboard) as? KeyControl)
        XCTAssertTrue(key.accessibilityActivate())
    }
    private func type(_ text: String, in keyboard: KeyboardViewController) throws {
        for character in text { try tap(character == " " ? "space" : String(character), in: keyboard) }
    }
    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), file: file, line: line)
    }
    private func withKeyboard(_ language: KeyboardLanguage,
                              _ body: (KeyboardViewController, TextViewProxy) async throws -> Void) async throws {
        let previous = UserDefaults.standard.string(forKey: KeyboardLanguage.preferenceKey)
        language.save()
        await withCheckedContinuation { continuation in
            PinyinEngine.shared.perform(.clear) { _ in continuation.resume() }
        }
        let proxy = TextViewProxy("", selection: NSRange(location: 0, length: 0))
        let keyboard = KeyboardViewController()
        keyboard.testingDocumentProxy = proxy
        keyboard.loadViewIfNeeded()
        keyboard.applyKeyboardPreferences(KeyboardPreferences())
        keyboard.view.frame = CGRect(x: 0, y: 0, width: 466, height: 320)
        keyboard.viewDidLayoutSubviews()
        defer {
            keyboard.viewWillDisappear(false)
            if let previous { UserDefaults.standard.set(previous, forKey: KeyboardLanguage.preferenceKey) }
            else { UserDefaults.standard.removeObject(forKey: KeyboardLanguage.preferenceKey) }
        }
        try await body(keyboard, proxy)
    }

    func testEnglishLegendsMatchDirectInputAcrossShiftCapsAndAutoCapitalization() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            let key = try XCTUnwrap(control("keyboard.key.a", in: keyboard) as? KeyControl)
            @MainActor func typeVisible(_ expected: String) throws {
                XCTAssertEqual(key.label.text, expected); XCTAssertEqual(key.accessibilityLabel, expected)
                let before = proxy.editor.text ?? ""
                try tap("a", in: keyboard)
                XCTAssertEqual(proxy.editor.text, before + expected)
            }
            try tap("shift", in: keyboard); try typeVisible("A"); try typeVisible("a")
            try tap("shift", in: keyboard); try tap("shift", in: keyboard)
            try typeVisible("A"); try typeVisible("A")
            try tap("shift", in: keyboard); try typeVisible("a")
            for (policy, context, expected): (UITextAutocapitalizationType, String, String) in [
                (.sentences, "Ready. ", "A"), (.sentences, "Here ", "a"), (.words, "Here ", "A"),
                (.allCharacters, "word", "A"), (.none, "", "a")
            ] {
                proxy.autocapitalizationType = policy; proxy.editor.text = context
                proxy.editor.selectedRange = NSRange(location: context.utf16.count, length: 0)
                keyboard.textDidChange(nil); try typeVisible(expected)
                try typeVisible(policy == .allCharacters ? "A" : "a")
            }
        }
    }

    func testChineseAlwaysLabelsPinyinInLowercaseAndLanguageLegendReversesInPlace() async throws {
        try await withKeyboard(.chinese) { keyboard, _ in
            // Drain the ordered Rime startup before testing immediate mode taps.
            await withCheckedContinuation { c in PinyinEngine.shared.perform(.prepare) { _ in c.resume() } }
            let key = try XCTUnwrap(control("keyboard.key.language", in: keyboard) as? KeyControl)
            let legend = try XCTUnwrap(key.languageLegend)
            XCTAssertFalse(legend.isUserInteractionEnabled); XCTAssertTrue(legend.accessibilityElementsHidden)
            XCTAssertEqual(key.accessibilityCustomActions?.first?.name, "Next keyboard")
            try tap("shift", in: keyboard)
            XCTAssertEqual(control("keyboard.key.a", in: keyboard)?.accessibilityLabel, "a")
            for target in [KeyboardLanguage.english, .chinese] {
                try tap("language", in: keyboard)
                XCTAssertTrue(key === control("keyboard.key.language", in: keyboard)); XCTAssertEqual(legend.language, target)
                XCTAssertEqual(key.accessibilityLabel, target.name)
            }
            legend.setLanguage(.english, animated: true, reduceMotion: true)
            XCTAssertTrue(controls(in: legend).allSatisfy { $0.layer.animationKeys()?.isEmpty != false })
        }
    }

    func testFlatLanguageCarouselCentersSelectionWithoutResizingKey() throws {
        let legend = LanguageKeyLegend()
        for size in [CGSize(width: 42, height: 44), CGSize(width: 30, height: 24), CGSize(width: 60, height: 44)] {
            legend.frame.size = size; legend.layoutIfNeeded()
            for language in [KeyboardLanguage.chinese, .english] {
                legend.setLanguage(language, animated: false)
                let labels = controls(in: legend).compactMap { $0 as? UILabel }
                XCTAssertEqual(labels.count, 2)
                let active = try XCTUnwrap(labels.first { $0.text == (language == .chinese ? "中" : "EN") })
                let other = try XCTUnwrap(labels.first { $0 !== active })
                let selected = active.convert(active.bounds, to: legend), inactive = other.convert(other.bounds, to: legend)
                XCTAssertEqual(selected.midX, legend.bounds.midX, accuracy: 0.001)
                XCTAssertEqual(selected.midY, legend.bounds.midY, accuracy: 0.001)
                XCTAssertEqual(inactive.midY, selected.midY, accuracy: 0.001)
                XCTAssertEqual(inactive.midX - selected.midX, language == .chinese ? -23.1 : 23.1, accuracy: 0.001)
                XCTAssertEqual(active.font, other.font)
                XCTAssertEqual(active.font.pointSize, 14)
                XCTAssertEqual(active.transform.a, 1); XCTAssertEqual(other.transform.d, 1)
                XCTAssertEqual(active.alpha, 1); XCTAssertEqual(other.alpha, 0.45, accuracy: 0.001)
                XCTAssertTrue(legend.clipsToBounds); XCTAssertTrue(legend.bounds.contains(selected))
                XCTAssertEqual(legend.bounds.size, size)
            }
        }
    }

    func testFlatCarouselRapidReversalReducedMotionAndResize() throws {
        let legend = LanguageKeyLegend(frame: CGRect(x: 0, y: 0, width: 42, height: 44))
        legend.setLanguage(.chinese, animated: false)
        legend.setLanguage(.english, animated: true, reduceMotion: false)
        legend.setLanguage(.chinese, animated: true, reduceMotion: false)
        legend.setLanguage(.english, animated: true, reduceMotion: true)
        legend.frame.size = CGSize(width: 50, height: 32); legend.layoutIfNeeded()
        let labels = controls(in: legend).compactMap { $0 as? UILabel }
        XCTAssertTrue(labels.allSatisfy { $0.layer.animationKeys()?.isEmpty != false })
        let active = try XCTUnwrap(labels.first { $0.text == "EN" })
        XCTAssertEqual(active.convert(active.bounds, to: legend).midX, 25, accuracy: 0.001)
        XCTAssertEqual(active.alpha, 1)
        XCTAssertEqual(LanguageKeyLegend.duration, 0.12)
    }

    func testTabletCharactersShareMidpointSizeAndLanguageKeySurvivesPaletteRebuild() async throws {
        try await withKeyboard(.chinese) { keyboard, _ in
            keyboard.testingTablet = true; keyboard.testingLandscape = true
            keyboard.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 370)
            keyboard.viewDidLayoutSubviews(); keyboard.view.layoutIfNeeded()
            let key = try XCTUnwrap(control("keyboard.key.language", in: keyboard))
            let metrics = KeyboardMetrics(width: 1024, landscape: true, tablet: true)
            for language in [KeyboardLanguage.chinese, .english] {
                XCTAssertEqual(key.accessibilityLabel, language.name)
                let a = try XCTUnwrap(control("keyboard.key.a", in: keyboard) as? KeyControl)
                let q = try XCTUnwrap(control("keyboard.key.q", in: keyboard) as? KeyControl)
                XCTAssertEqual(a.label.font.pointSize, metrics.fontSize * 5 / 6)
                XCTAssertEqual(q.label.font, a.label.font)
                XCTAssertTrue(q.accessibilityCustomActions?.contains { $0.name == "1" } == true)
                try tap("language", in: keyboard)
                XCTAssertTrue(key === control("keyboard.key.language", in: keyboard))
            }
        }
    }

    func testWideTabletNumberRowAndSymbolPage() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            keyboard.testingTablet = true
            keyboard.testingLandscape = true
            keyboard.view.frame = CGRect(x: 0, y: 0, width: 1376, height: 390)
            keyboard.viewDidLayoutSubviews()
            keyboard.view.layoutIfNeeded()
            let one = try XCTUnwrap(control("keyboard.key.1", in: keyboard) as? KeyControl)
            let q = try XCTUnwrap(control("keyboard.key.q", in: keyboard) as? KeyControl)
            XCTAssertTrue(one.accessibilityCustomActions?.contains { $0.name == "!" } == true)
            XCTAssertFalse(q.accessibilityCustomActions?.contains { $0.name == "1" } == true)
            try tap("1", in: keyboard)
            try tap("123", in: keyboard)
            try tap("€", in: keyboard)
            try tap("ABC", in: keyboard)
            XCTAssertEqual(proxy.editor.text, "1€")
            XCTAssertNotNil(control("keyboard.key.q", in: keyboard))
        }
    }

    func testTabletFlickAndPalettes() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            keyboard.testingTablet = true
            keyboard.testingLandscape = false
            keyboard.view.frame = CGRect(x: 0, y: 0, width: 834, height: 338)
            keyboard.viewDidLayoutSubviews()
            keyboard.view.layoutIfNeeded()
            let q = try XCTUnwrap(control("keyboard.key.q", in: keyboard) as? KeyControl)
            let origin = CGPoint(x: q.bounds.midX, y: q.bounds.midY)
            for distance: CGFloat in [25, 4] {
                XCTAssertTrue(q.press(at: 0, point: origin))
                XCTAssertTrue(q.movePress(to: CGPoint(x: origin.x, y: origin.y + distance), at: 0.08))
                if distance > 20 { q.advancePress(to: 0.6) }
                q.releasePress()
            }
            XCTAssertEqual(proxy.editor.text.lowercased(), "1q")
            for (button, expected) in [("123", "@"), ("#+=", "€"), ("123", "1"), ("ABC", "a")] {
                try tap(button, in: keyboard)
                keyboard.view.layoutIfNeeded()
                XCTAssertNotNil(control("keyboard.key.\(expected)", in: keyboard))
            }
        }
    }

    func testEnglishInsertsDirectlyWithoutChineseCandidatesOrMarkedText() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            try type("haode wozhidaole hello world meeting", in: keyboard)
            XCTAssertEqual(proxy.editor.text, "haode wozhidaole hello world meeting")
            XCTAssertNil(proxy.editor.markedTextRange)
            XCTAssertNil(control("candidate.0", in: keyboard))
            try tap("return", in: keyboard)
            XCTAssertTrue(proxy.editor.text.hasSuffix("\n"))
            let delete = try XCTUnwrap(control("keyboard.key.delete", in: keyboard) as? KeyControl)
            delete.press(at: 0, point: .zero); delete.advancePress(to: 0.4)
            delete.advancePress(to: 0.5); delete.releasePress()
            XCTAssertTrue(proxy.editor.text.hasSuffix("meetin"))
            XCTAssertEqual(proxy.backspaces, 2)
        }
    }

    func testEnglishAutomaticCorrectionUndoAndIndependentSuggestions() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            try type("teh", in: keyboard)
            XCTAssertEqual(control("candidate.typing.0", in: keyboard)?.accessibilityLabel, "teh")
            XCTAssertEqual(control("candidate.typing.1", in: keyboard)?.accessibilityLabel, "the")
            XCTAssertFalse(control("candidate.typing.0", in: keyboard)?.accessibilityTraits.contains(.selected) == true)
            try tap("space", in: keyboard)
            XCTAssertEqual(proxy.editor.text, "the ")
            try tap("delete", in: keyboard)
            XCTAssertEqual(proxy.editor.text, "teh")
            try tap("space", in: keyboard)
            XCTAssertEqual(proxy.editor.text, "teh ")
            keyboard.applyKeyboardPreferences(KeyboardPreferences(autoCorrectionEnabled: false))
            try type("adn ", in: keyboard)
            XCTAssertEqual(proxy.editor.text, "teh and ")
            XCTAssertNil(control("candidate.typing.0", in: keyboard))
        }
    }

    func testEnglishCandidateTapReplacesOwnedWordAndKeepsTyping() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            try type("recieve", in: keyboard)
            let candidate = try XCTUnwrap(control("candidate.typing.1", in: keyboard) as? UIControl)
            XCTAssertEqual(candidate.accessibilityLabel, "receive")
            candidate.sendActions(for: .touchUpInside)
            XCTAssertEqual(proxy.editor.text, "receive ")
            try type("hello", in: keyboard)
            XCTAssertEqual(proxy.editor.text, "receive hello")
        }
    }

    func testEnglishHeaderOwnershipAndStaleButtonAcrossTransitions() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            XCTAssertFalse(keyboard.hasDisplayableEnglishWords)
            try type("hel", in: keyboard); XCTAssertTrue(keyboard.hasDisplayableEnglishWords)
            let held = try XCTUnwrap(control("candidate.typing.1", in: keyboard) as? UIControl)
            try tap("123", in: keyboard); XCTAssertFalse(keyboard.hasDisplayableEnglishWords)
            try tap("ABC", in: keyboard); held.sendActions(for: .touchUpInside)
            XCTAssertEqual(proxy.editor.text, "hel"); XCTAssertFalse(keyboard.hasDisplayableEnglishWords)
            try type(" good ", in: keyboard); XCTAssertTrue(keyboard.hasDisplayableEnglishWords)
            XCTAssertEqual(control("candidate.typing.0", in: keyboard)?.accessibilityLabel, "morning")
            try tap("language", in: keyboard); XCTAssertFalse(keyboard.hasDisplayableEnglishWords)
            try tap("language", in: keyboard); XCTAssertFalse(keyboard.hasDisplayableEnglishWords)
        }
    }
    func testTapCannotUseOldContextBetweenSelectionOrTextCallbacks() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            keyboard.testingFullAccess = false
            for selection in [false, true] {
                try type("teh", in: keyboard)
                let held = try XCTUnwrap(control("candidate.typing.1", in: keyboard) as? UIControl)
                let backspacesBeforeTap = proxy.backspaces
                if selection { keyboard.selectionWillChange(nil) } else { keyboard.textWillChange(nil) }
                XCTAssertFalse(keyboard.hasDisplayableEnglishWords); held.sendActions(for: .touchUpInside)
                XCTAssertTrue(proxy.editor.text.hasSuffix("teh")); XCTAssertEqual(proxy.backspaces, backspacesBeforeTap)
                if selection { keyboard.selectionDidChange(nil) } else { keyboard.textDidChange(nil) }
                try tap("space", in: keyboard)
            }
        }
    }
    func testEnglishCandidatesAppearInSearchFieldsWithAutomaticAssistanceOff() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            proxy.keyboardType = .webSearch
            proxy.autocorrectionType = .no; proxy.spellCheckingType = .no; proxy.inlinePredictionType = .no
            keyboard.textDidChange(nil)
            try type("hel", in: keyboard)
            XCTAssertTrue(keyboard.hasDisplayableEnglishWords)
            XCTAssertEqual(control("candidate.typing.1", in: keyboard)?.accessibilityLabel?.lowercased(), "hello")
            XCTAssertEqual(proxy.editor.text.lowercased(), "hel")
            try tap("space", in: keyboard)
            XCTAssertEqual(proxy.editor.text.lowercased(), "hel ")
        }
    }

    func testEnglishRespectsHostCapitalizationAndLiteralFields() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            proxy.autocapitalizationType = .words; keyboard.textDidChange(nil)
            try type("hel good ", in: keyboard); XCTAssertEqual(proxy.editor.text, "Hel Good ")
            XCTAssertEqual(control("candidate.typing.0", in: keyboard)?.accessibilityLabel, "Morning")
            proxy.autocapitalizationType = .allCharacters; keyboard.textDidChange(nil)
            try type("hel ", in: keyboard); XCTAssertEqual(proxy.editor.text, "Hel Good HEL ")
            proxy.keyboardType = .emailAddress; keyboard.textDidChange(nil)
            try type("hel", in: keyboard); XCTAssertEqual(proxy.editor.text, "Hel Good HEL hel")
            XCTAssertFalse(keyboard.hasDisplayableEnglishWords)
        }
    }
    func testChineseInlineCompositionAndSpaceCommitRemainChinese() async throws {
        try await withKeyboard(.chinese) { keyboard, proxy in
            try type("wozhidaole", in: keyboard)
            try await waitUntil { control("candidate.0", in: keyboard)?.accessibilityLabel == "我知道了" }
            XCTAssertNotNil(proxy.editor.markedTextRange)
            XCTAssertNil(control("candidate.english", in: keyboard))
            try tap("space", in: keyboard)
            try await waitUntil { proxy.editor.text == "我知道了" && proxy.editor.markedTextRange == nil }
        }
    }

    func testChineseTypoCandidateCommitsDisplayedCorrectionOnSpace() async throws {
        try await withKeyboard(.chinese) { keyboard, proxy in
            try type("wozhdiao", in: keyboard)
            try await waitUntil { control("candidate.correction.0", in: keyboard)?.accessibilityLabel == "我知道" }
            XCTAssertNotNil(proxy.editor.markedTextRange)
            try tap("space", in: keyboard)
            try await waitUntil { proxy.editor.text == "我知道" && proxy.editor.markedTextRange == nil }
        }
    }

    func testChineseModeAcceptsEnglishThenChineseWithoutExperimentalSetting() async throws {
        try await withKeyboard(.chinese) { keyboard, proxy in
            try type("design", in: keyboard)
            try await waitUntil { control("candidate.english", in: keyboard)?.accessibilityLabel == "design" }
            XCTAssertEqual(control("candidate.english", in: keyboard)?.accessibilityLabel, "design",
                           "Rendered candidates: \(controls(in: keyboard.view).filter { $0.accessibilityIdentifier?.hasPrefix("candidate.") == true }.map { "\($0.accessibilityIdentifier ?? "")=\($0.accessibilityLabel ?? "")" })")
            XCTAssertTrue(control("candidate.english", in: keyboard)?.accessibilityTraits.contains(.selected) == true)
            XCTAssertNotNil(proxy.editor.markedTextRange)
            try tap("space", in: keyboard)
            try await waitUntil { proxy.editor.text == "design " && proxy.editor.markedTextRange == nil }
            try type("zoucha ", in: keyboard)
            try await waitUntil { proxy.editor.text == "design 走查" && proxy.editor.markedTextRange == nil }
            try type("layout ", in: keyboard)
            try await waitUntil { proxy.editor.text == "design 走查layout " && proxy.editor.markedTextRange == nil }
            XCTAssertEqual(control("keyboard.key.language", in: keyboard)?.accessibilityLabel, "Chinese")
            XCTAssertEqual(KeyboardLanguage.load(), .chinese)
        }
    }

    func testSwitchPreservesVisibleSpellingAndAllowsChineseAgain() async throws {
        try await withKeyboard(.chinese) { keyboard, proxy in
            try type("nihao", in: keyboard)
            // The abbreviated "ni h" can already suggest 你好 while a and o are queued.
            try await waitUntil {
                proxy.editor.text.filter(\.isLetter) == "nihao" &&
                    control("candidate.0", in: keyboard)?.accessibilityLabel == "你好"
            }
            let visibleSpelling = proxy.editor.text!
            try tap("language", in: keyboard)
            XCTAssertEqual(control("keyboard.key.language", in: keyboard)?.accessibilityLabel, "English")
            XCTAssertEqual(proxy.editor.text, visibleSpelling)
            XCTAssertNil(proxy.editor.markedTextRange)
            try type(" hello ", in: keyboard)
            XCTAssertEqual(proxy.editor.text, visibleSpelling + " hello ")
            try tap("language", in: keyboard)
            try type("haode", in: keyboard); try tap("space", in: keyboard)
            try await waitUntil { proxy.editor.text == visibleSpelling + " hello 好的" }
            XCTAssertEqual(control("keyboard.key.language", in: keyboard)?.accessibilityLabel, "Chinese")
        }
    }

    func testSwitchQueuedDuringPinyinPreservesSubsequentEnglishTaps() async throws {
        try await withKeyboard(.chinese) { keyboard, proxy in
            try type("ni", in: keyboard)
            try tap("language", in: keyboard)
            try type("hello", in: keyboard)
            try await waitUntil { proxy.editor.text == "nihello" }
            XCTAssertEqual(control("keyboard.key.language", in: keyboard)?.accessibilityLabel, "English")
            XCTAssertNil(proxy.editor.markedTextRange)
            XCTAssertNil(control("candidate.0", in: keyboard))
            XCTAssertEqual(KeyboardLanguage.load(), .english)
            let reopened = KeyboardViewController()
            reopened.testingDocumentProxy = proxy
            reopened.loadViewIfNeeded()
            XCTAssertEqual(control("keyboard.key.language", in: reopened)?.accessibilityLabel, "English")
        }
    }

    func testSwitchIsAvailableBesideEmojiOnSymbolPages() async throws {
        try await withKeyboard(.chinese) { keyboard, _ in
            try tap("123", in: keyboard)
            try await waitUntil { control("keyboard.key.#+=", in: keyboard) != nil }
            try tap("#+=", in: keyboard)
            let language = try XCTUnwrap(control("keyboard.key.language", in: keyboard))
            let emoji = try XCTUnwrap(control("keyboard.key.globe", in: keyboard))
            let row = try XCTUnwrap(language.superview as? UIStackView)
            let index = try XCTUnwrap(row.arrangedSubviews.firstIndex(of: language))
            XCTAssertTrue(row.arrangedSubviews[index + 1] === emoji)
            try tap("language", in: keyboard)
            XCTAssertNotNil(control("keyboard.key.a", in: keyboard))
            XCTAssertEqual(control("keyboard.key.language", in: keyboard)?.accessibilityLabel, "English")
        }
    }

    func testLanguagePreferenceDefaultsToChineseAndPersistsIndependently() throws {
        let suite = "vvhisper-language-test-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(KeyboardLanguage.load(from: defaults), .chinese)
        KeyboardLanguage.english.save(to: defaults)
        XCTAssertEqual(KeyboardLanguage.load(from: defaults), .english)
        defaults.set("mixed", forKey: KeyboardLanguage.preferenceKey)
        XCTAssertEqual(KeyboardLanguage.load(from: defaults), .chinese)
    }

    func testExperimentKeepsEnglishModeDirectAndLanguageSwitchAvailable() async throws {
        try await withKeyboard(.english) { keyboard, proxy in
            keyboard.applyKeyboardPreferences(KeyboardPreferences(mixedTypingEnabled: true))
            try type("haode hello ", in: keyboard)
            XCTAssertEqual(proxy.editor.text, "haode hello ")
            XCTAssertNil(proxy.editor.markedTextRange)
            XCTAssertNil(control("candidate.0", in: keyboard))
            try tap("language", in: keyboard)
            let key = try XCTUnwrap(control("keyboard.key.language", in: keyboard) as? KeyControl)
            XCTAssertNil(key.label.text)
            XCTAssertEqual(key.languageLegend?.language, .chinese)
            XCTAssertEqual(key.accessibilityLabel, "Mixed Chinese and English")
            try type("haode ", in: keyboard)
            try await waitUntil { proxy.editor.text == "haode hello 好的" }
            XCTAssertNil(control("candidate.english", in: keyboard))
            keyboard.applyKeyboardPreferences(KeyboardPreferences())
            XCTAssertNil(key.label.text)
            XCTAssertEqual(key.accessibilityLabel, "Chinese")
            XCTAssertEqual(KeyboardLanguage.load(), .chinese)
        }
    }

    func testEnablingExperimentKeepsCurrentWordAndAppliesToNextWord() async throws {
        try await withKeyboard(.chinese) { keyboard, proxy in
            try type("haode", in: keyboard)
            try await waitUntil { control("candidate.0", in: keyboard)?.accessibilityLabel == "好的" }
            let spelling = proxy.editor.text
            keyboard.applyKeyboardPreferences(KeyboardPreferences(mixedTypingEnabled: true))
            XCTAssertEqual(proxy.editor.text, spelling)
            XCTAssertNotNil(proxy.editor.markedTextRange)
            XCTAssertNil(control("candidate.english", in: keyboard))
            try tap("space", in: keyboard)
            try await waitUntil { proxy.editor.text == "好的" && proxy.editor.markedTextRange == nil }
            try tap("shift", in: keyboard)
            try type("can", in: keyboard)
            try await waitUntil { control("candidate.english", in: keyboard)?.accessibilityLabel == "Can" }
            XCTAssertNotNil(control("candidate.0", in: keyboard))
            XCTAssertTrue(control("candidate.english", in: keyboard)?.accessibilityTraits.contains(.selected) == true)
            try tap("space", in: keyboard)
            try await waitUntil { proxy.editor.text == "好的Can " && proxy.editor.markedTextRange == nil }
        }
    }

    func testDisablingDuringPendingTypingPreservesQueuedMixedWordThenRestoresChinese() async throws {
        try await withKeyboard(.chinese) { keyboard, proxy in
            keyboard.applyKeyboardPreferences(KeyboardPreferences(mixedTypingEnabled: true))
            // Wait for startup so the first key starts a composition immediately.
            try type("a", in: keyboard)
            try await waitUntil { control("candidate.0", in: keyboard) != nil }
            try tap("delete", in: keyboard)
            try await waitUntil { proxy.editor.text.isEmpty && proxy.editor.markedTextRange == nil }
            try tap("shift", in: keyboard)
            try type("can", in: keyboard)
            keyboard.applyKeyboardPreferences(KeyboardPreferences())
            try tap("space", in: keyboard)
            try await waitUntil { proxy.editor.text == "Can " && proxy.editor.markedTextRange == nil }
            try type("haode", in: keyboard)
            try await waitUntil { control("candidate.0", in: keyboard)?.accessibilityLabel == "好的" }
            XCTAssertNil(control("candidate.english", in: keyboard))
            XCTAssertEqual(control("keyboard.key.language", in: keyboard)?.accessibilityLabel, "Chinese")
            try tap("space", in: keyboard)
            try await waitUntil { proxy.editor.text == "Can 好的" }
        }
    }
}
