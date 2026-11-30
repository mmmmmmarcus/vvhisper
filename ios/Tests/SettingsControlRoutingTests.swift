import UIKit
import XCTest
@testable import vvhisper

@MainActor final class SettingsControlRoutingTests: XCTestCase {
    private func cell(_ page: SettingsTableViewController, _ row: SettingsRow) throws -> UITableViewCell {
        page.loadViewIfNeeded()
        return page.tableView(page.tableView, cellForRowAt: try XCTUnwrap(page.path(to: row)))
    }
    private func toggle(_ page: SettingsTableViewController, _ row: SettingsRow) throws -> UISwitch {
        try XCTUnwrap(cell(page, row).accessoryView as? UISwitch)
    }
    private func descendants(_ view: UIView) -> [UIView] { view.subviews.flatMap { [$0] + descendants($0) } }

    func testHapticFineAdjustmentRollbackAndReopen() throws {
        var stored = KeyboardPreferences(hapticStrength: 0.45, hapticSharpness: 0.88, mixedTypingEnabled: true)
        var fail = false
        func open() -> MainSettingsViewController {
            MainSettingsViewController(page: .haptics, loadPreferences: { stored }, savePreferences: {
                if fail { throw CocoaError(.fileWriteNoPermission) }; stored = $0
            })
        }
        let first = open()
        let strength = try cell(first, .strength)
        let stepper = try XCTUnwrap(descendants(strength).compactMap { $0 as? UIStepper }.first)
        XCTAssertEqual(stepper.accessibilityIdentifier, "keyboard.haptic-strength.fine")
        stepper.value = 46; stepper.sendActions(for: .valueChanged)
        XCTAssertEqual(stored.hapticStrength, 0.46); XCTAssertEqual(stored.hapticSharpness, 0.88)
        XCTAssertTrue(first.setHaptics(strength: 0)); XCTAssertEqual(stepper.accessibilityValue, "Off")
        let reopened = open(); fail = true
        let sharpness = try cell(reopened, .sharpness)
        XCTAssertFalse(reopened.setHaptics(sharpness: 0.4))
        let slider = try XCTUnwrap(descendants(sharpness).compactMap { $0 as? UISlider }.first)
        XCTAssertEqual(slider.accessibilityIdentifier, "keyboard.haptic-sharpness"); XCTAssertEqual(slider.value, 0.88)
        XCTAssertTrue(stored.mixedTypingEnabled); XCTAssertEqual(stored.hapticStrength, 0)
    }

    func testOpenHapticsPageKeepsIndependentChangesWhenSteppingStrength() throws {
        var stored = KeyboardPreferences(hapticStrength: 0.45, hapticSharpness: 0.70, mixedTypingEnabled: false)
        let page = MainSettingsViewController(page: .haptics, loadPreferences: { stored }, savePreferences: { stored = $0 })
        let stepper = try XCTUnwrap(descendants(cell(page, .strength)).compactMap { $0 as? UIStepper }.first)
        stored.mixedTypingEnabled = true
        stored.hapticSharpness = 0.62
        stepper.value = 46; stepper.sendActions(for: .valueChanged)
        XCTAssertEqual(stored.hapticStrength, 0.46); XCTAssertTrue(stored.mixedTypingEnabled)
        XCTAssertEqual(stored.hapticSharpness, 0.62)
        XCTAssertEqual(try descendants(cell(page, .sharpness)).compactMap { $0 as? UIStepper }.first?.value, 62)
    }

    func testLockedReadFallbackDoesNotReplaceLastDisplayedValuesOnSaveFailure() throws {
        let stored = KeyboardPreferences(hapticStrength: 0.33, hapticSharpness: 0.82, mixedTypingEnabled: true)
        var locked = false, writes = 0
        let page = MainSettingsViewController(page: .haptics, loadPreferences: { locked ? .init() : stored },
            savePreferences: { _ in writes += 1; throw CocoaError(.fileWriteNoPermission) })
        let stepper = try XCTUnwrap(descendants(cell(page, .strength)).compactMap { $0 as? UIStepper }.first)
        let slider = try XCTUnwrap(descendants(cell(page, .sharpness)).compactMap { $0 as? UISlider }.first)
        locked = true
        stepper.value = 45; stepper.sendActions(for: .valueChanged)
        XCTAssertEqual(writes, 1); XCTAssertEqual(stepper.value, 33); XCTAssertEqual(slider.value, 0.82)
    }

    func testTypingPreferencesRoundTripIndependentlyAndRestoreOnFailure() throws {
        var stored = KeyboardPreferences(hapticStrength: 0.38, mixedTypingEnabled: true)
        var fail = false
        func open() -> TypingSettingsViewController {
            TypingSettingsViewController(load: { stored }, save: {
                if fail { throw CocoaError(.fileWriteNoPermission) }; stored = $0
            })
        }
        let page = open(); let mixed = try toggle(page, .mixedTyping)
        XCTAssertEqual(mixed.accessibilityIdentifier, "keyboard.mixed-typing"); XCTAssertTrue(mixed.isOn)
        mixed.isOn = false; mixed.sendActions(for: .valueChanged)
        XCTAssertFalse(try toggle(open(), .mixedTyping).isOn)
        let english = try toggle(page, .englishSuggestions); english.isOn = false; english.sendActions(for: .valueChanged)
        XCTAssertFalse(stored.autoCorrectionEnabled); XCTAssertTrue(stored.smartSpacingEnabled)
        XCTAssertEqual(stored.hapticStrength, 0.38)
        fail = true; mixed.isOn = true; mixed.sendActions(for: .valueChanged)
        XCTAssertFalse(mixed.isOn); XCTAssertFalse(stored.mixedTypingEnabled)
    }

    func testShortSentencePunctuationRestoresExistingStoredValue() throws {
        let suite = "settings.routing.\(UUID())"; let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        DictationOutputSettings(sentencePunctuation: false).save(defaults)
        func open() -> MainSettingsViewController {
            MainSettingsViewController(page: .dictation, loadPreferences: { .init() }, savePreferences: { _ in XCTFail("Unexpected write") }, outputDefaults: defaults)
        }
        let page = open(), control = try toggle(page, .sentencePunctuation)
        XCTAssertEqual(control.accessibilityIdentifier, "dictation.sentence-punctuation"); XCTAssertFalse(control.isOn)
        control.isOn = true; control.sendActions(for: .valueChanged)
        XCTAssertTrue(try toggle(open(), .sentencePunctuation).isOn)
    }
}
