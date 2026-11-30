import XCTest
@testable import vvhisper

final class SettingsMenuRoutingTests: XCTestCase {
    func testHomeHasSevenTaskEntriesAndNoInstructionalFooters() {
        let sections = SettingsPage.home.sections
        XCTAssertEqual(sections.map(\.header), ["Keyboard", "Voice", "Tools"])
        XCTAssertEqual(sections.map(\.rows), [[.typingAssistance, .snippets, .haptics], [.dictation], [.setup, .syncTransfer, .diagnostics]])
        XCTAssertTrue(sections.allSatisfy { $0.footer == nil })
    }

    func testAllControlsHaveOneOwnerAndStableIdentifiers() {
        let rows = SettingsPage.allCases.flatMap { $0.sections.flatMap(\.rows) }
        let retained = ["voice-status", "settings.polishing", "settings.sentence-punctuation", "settings.sync-transfer",
                        "settings.try-keyboard", "settings.keyboard-settings", "settings.typing-assistance", "settings.snippets",
                        "settings.keyboard-dimensions", "keyboard.haptic-strength", "keyboard.haptic-sharpness", "settings.test-haptic",
                        "settings.mixed-typing", "settings.dictation-timing", "settings.copy-dictation-timing",
                        "typing.auto-correction", "typing.smart-spacing"]
        XCTAssertEqual(Set(rows.map(\.rawValue)), Set(retained + ["settings.haptics", "settings.dictation", "settings.keyboard-setup", "settings.diagnostics"]))
        XCTAssertEqual(rows.count, Set(rows).count)
        XCTAssertEqual(Set(rows), Set(SettingsRow.allCases))
    }

    func testTaskPagesKeepControlsBesideTheirConsequences() {
        XCTAssertEqual(SettingsPage.typing.sections.map(\.rows), [[.englishSuggestions, .smartSpacing], [.mixedTyping]])
        XCTAssertEqual(SettingsPage.typing.sections.last?.header, "Chinese Input")
        XCTAssertEqual(SettingsPage.haptics.sections.flatMap(\.rows), [.strength, .sharpness, .testTap])
        XCTAssertEqual(SettingsPage.dictation.sections.map(\.rows), [[.voiceStatus], [.sentencePunctuation, .polishing]])
        XCTAssertEqual(SettingsPage.setup.sections.flatMap(\.rows), [.keyboardSettings, .tryKeyboard])
        XCTAssertEqual(SettingsPage.diagnostics.sections.map(\.rows), [[.keyboardDimensions], [.timingSummary, .copyTiming]])
    }
}
