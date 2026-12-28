import XCTest
import UIKit
@testable import vvhisper

@MainActor final class PillsAndTabletTests: XCTestCase {
    func testDoubleSpaceIsOwnedTimedAndLanguageAware() {
        for language in [KeyboardLanguage.english, .chinese] {
            let proxy = TextViewProxy("hello ", selection: .init(location: 6, length: 0))
            let spaces = DoubleSpacePeriod(); spaces.remember(in: proxy, now: 10)
            XCTAssertTrue(spaces.replaceIfMatching(in: proxy, language: language, now: 10.2))
            XCTAssertEqual(proxy.editor.text, language == .chinese ? "hello。" : "hello. ")
            XCTAssertFalse(spaces.replaceIfMatching(in: proxy, language: language, now: 10.3))
        }
        for variant in 0..<5 {
            let proxy = TextViewProxy("hello ", selection: .init(location: 6, length: 0))
            let spaces = DoubleSpacePeriod(); spaces.remember(in: proxy, now: 10)
            switch variant {
            case 0: proxy.documentIdentifier = UUID()
            case 1: proxy.insertText("changed")
            case 2: proxy.keyboardType = .URL
            case 3: proxy.editor.selectedRange = .init(location: 0, length: 0)
            default: break
            }
            XCTAssertFalse(spaces.replaceIfMatching(in: proxy, language: .english, now: variant == 4 ? 11 : 10.2))
        }
    }
    func testEmptyDictationIsQuietAndDoesNotDeleteSelectionOrSend() {
        let proxy = TextViewProxy("keep this", selection: .init(location: 0, length: 4))
        proxy.returnKeyType = .send
        let id = UUID()
        let active = DictationTextSession(id: id, proxy: proxy)
        active.finishRecording(submitAfterPolish: true)
        XCTAssertEqual(active.receive(VoiceReply(id: id, text: "", isFinal: true), in: proxy), .finished)
        XCTAssertEqual(proxy.editor.text, "keep this"); XCTAssertFalse(active.needsManualSend)
    }
    private func descendants(_ view: UIView) -> [UIView] { view.subviews.flatMap { [$0] + descendants($0) } }
    func testTabletLayoutMatchesWindowAndNarrowWindowFallsBack() throws {
        let saved = UserDefaults.standard.object(forKey: KeyboardLayoutMode.preferenceKey)
        KeyboardLayoutMode.full.save()
        defer { UserDefaults.standard.set(saved, forKey: KeyboardLayoutMode.preferenceKey) }
        let savedLanguage = UserDefaults.standard.object(forKey: KeyboardLanguage.preferenceKey)
        KeyboardLanguage.chinese.save()
        defer { UserDefaults.standard.set(savedLanguage, forKey: KeyboardLanguage.preferenceKey) }
        let keyboard = KeyboardViewController()
        keyboard.testingTablet = true; keyboard.testingLandscape = true
        keyboard.testingDocumentProxy = TextViewProxy("", selection: .init(location: 0, length: 0))
        keyboard.loadViewIfNeeded()
        defer { keyboard.viewWillDisappear(false) }
        let windows: [(width: CGFloat, landscape: Bool)] = [
            (600, false), (744, false), (834, false), (1024, false), (1032, false),
            (1024, true), (1194, true), (1210, true), (1366, true), (1408, true)
        ]
        for (width, landscape) in windows {
            keyboard.testingLandscape = landscape
            let metrics = KeyboardMetrics(width: width, landscape: landscape, tablet: true)
            keyboard.view.frame = CGRect(x: 0, y: 0, width: width, height: metrics.contentHeight)
            keyboard.viewDidLayoutSubviews(); keyboard.view.layoutIfNeeded()
            let keys = descendants(keyboard.view).compactMap { $0 as? KeyControl }
            func frame(_ value: String) throws -> CGRect {
                let key = try XCTUnwrap(keys.first { $0.value == value })
                return key.convert(key.bounds, to: keyboard.view)
            }
            XCTAssertEqual(keys.filter { $0.isCircularPalette }.count, 2)
            XCTAssertFalse(keys.contains { ["1", "0", "left", "right"].contains($0.value) })
            XCTAssertTrue(metrics.tablet); XCTAssertFalse(metrics.split)
            var rows: [Int: [String]] = [:]
            for key in keys {
                let y = Int(key.convert(key.bounds, to: keyboard.view).minY.rounded())
                rows[y, default: []].append(key.value)
            }
            let rowKeys = rows.sorted { $0.key < $1.key }.map(\.value)
            let expectedRows = [
                "tab q w e r t y u i o p delete",
                "language a s d f g h j k l return",
                "shift z x c v b n m ， 。 shift",
                "emoji 123 dictate space 123 dismiss"
            ].map { $0.split(separator: " ").map(String.init) }
            XCTAssertEqual(rowKeys, expectedRows)
            if width == 1408 {
                // Key geometry from the iPadOS 27.3 screenshot. Header and
                // bottom insets here are relative to the extension view.
                try XCTAssertEqual(frame("tab").minX, 15, accuracy: 1)
                try XCTAssertEqual(frame("q").minX, 126.5, accuracy: 1)
                try XCTAssertEqual(frame("q").minY, 45, accuracy: 1)
                try XCTAssertEqual(frame("q").width, 97.5, accuracy: 1)
                try XCTAssertEqual(frame("q").height, 88, accuracy: 1)
                try XCTAssertEqual(frame("a").minX, 182, accuracy: 1)
                try XCTAssertEqual(frame("return").minX, 1184.5, accuracy: 1)
                try XCTAssertEqual(frame("z").minX, 216, accuracy: 1)
                try XCTAssertEqual(frame("space").minX, 349, accuracy: 1)
                try XCTAssertEqual(frame("space").width, 728, accuracy: 1)
                try XCTAssertEqual(frame("dismiss").maxX, 1393, accuracy: 1)
                try XCTAssertEqual(frame("dismiss").maxY - frame("q").minY, 388, accuracy: 1)
            }
            XCTAssertTrue(keys.allSatisfy { $0.bounds.width >= 28 && $0.bounds.height >= 44 })
            let image = UIGraphicsImageRenderer(bounds: keyboard.view.bounds).image { keyboard.view.layer.render(in: $0.cgContext) }
            try? image.pngData()?.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("vvhisper-ipad-\(Int(width)).png"))
        }
        XCTAssertFalse(KeyboardMetrics(width: 375, tablet: true).tablet)
    }
    func testShortcutsRequireRevealOnSymbolsWithNoMenuOrGesturePill() async throws {
        let saved = KeyboardLayoutMode.load(); KeyboardLayoutMode.full.save()
        defer { saved.save() }
        let keyboard = KeyboardViewController(); keyboard.testingTablet = false; keyboard.testingLandscape = false
        keyboard.testingDocumentProxy = TextViewProxy("", selection: .init(location: 0, length: 0)); keyboard.loadViewIfNeeded()
        defer { keyboard.viewWillDisappear(false) }
        await withCheckedContinuation { c in PinyinEngine.shared.perform(.prepare) { _ in c.resume() } }
        for width: CGFloat in [375, 466, 655] {
            keyboard.view.frame = CGRect(x: 0, y: 0, width: width, height: KeyboardMetrics(width: width).contentHeight)
            keyboard.viewDidLayoutSubviews(); keyboard.view.layoutIfNeeded()
            let helpers = try XCTUnwrap(descendants(keyboard.view).first { $0.accessibilityIdentifier == "keyboard.input-helpers" })
            XCTAssertTrue(helpers.isHidden)
            for id in ["keyboard.open-1password", "keyboard.open-messages", "keyboard.shortcut-pill", "keyboard.paste", "keyboard.open-phone"] {
                XCTAssertNil(descendants(keyboard.view).first { $0.accessibilityIdentifier == id })
            }
            XCTAssertFalse(descendants(keyboard.view).contains { $0 is GesturePill })
            let symbol = try XCTUnwrap(descendants(keyboard.view).compactMap { $0 as? KeyControl }.first { $0.value == "123" })
            _ = symbol.accessibilityActivate(); keyboard.view.layoutIfNeeded()
            XCTAssertTrue(helpers.isHidden)
            let empty = try XCTUnwrap(descendants(keyboard.view).compactMap { $0 as? EmptyCandidateStripe }.first)
            XCTAssertTrue(empty.accessibilityActivate())
            XCTAssertFalse(helpers.isHidden)
            for id in ["keyboard.clipboard-history", "keyboard.snippet"] {
                XCTAssertNil(descendants(keyboard.view).first { $0.accessibilityIdentifier == id })
            }
            _ = try XCTUnwrap(descendants(keyboard.view).compactMap { $0 as? KeyControl }.first { $0.value == "ABC" }).accessibilityActivate()
        }
    }
}
