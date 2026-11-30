import XCTest
@testable import vvhisper

final class SettingsMenuRoutingTests: XCTestCase {
    func testEachExistingControlIsReachableExactlyOnce() {
        let expected = ["voice-status", "settings.polishing", "settings.sentence-punctuation",
                        "settings.sync-transfer", "settings.try-keyboard", "settings.keyboard-settings",
                        "settings.typing-assistance", "settings.snippets", "settings.keyboard-dimensions",
                        "keyboard.haptic-strength", "keyboard.haptic-sharpness", "settings.test-haptic",
                        "settings.mixed-typing", "settings.dictation-timing", "settings.copy-dictation-timing"]
        let rows = SettingsSection.allCases.flatMap(\.rows)
        XCTAssertEqual(rows.map(\.rawValue).sorted(), expected.sorted())
        XCTAssertEqual(Set(rows), Set(SettingsRow.allCases))
    }
}
