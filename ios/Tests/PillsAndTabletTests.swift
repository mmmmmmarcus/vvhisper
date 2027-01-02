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
            (1024, true), (1194, true), (1210, true), (1366, true), (1376, true), (1408, true)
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
            let wide = landscape ? [1366, 1376].contains(width) : width >= 1024
            XCTAssertFalse(keys.contains { $0.isCircularPalette })
            XCTAssertEqual(metrics.hasNumberRow, wide)
            XCTAssertTrue(metrics.tablet); XCTAssertFalse(metrics.split)
            var rows: [Int: [String]] = [:]
            for key in keys {
                let y = Int(key.convert(key.bounds, to: keyboard.view).minY.rounded())
                rows[y, default: []].append(key.value)
            }
            let rowKeys = rows.sorted { $0.key < $1.key }.map(\.value)
            let expectedRows = (wide ? [
                "` 1 2 3 4 5 6 7 8 9 0 - = delete",
                "tab q w e r t y u i o p 【 】 \\",
                "language a s d f g h j k l ； 」 return",
                "shift z x c v b n m ， 。 / shift",
                "emoji 123 dictate space 123 dismiss"
            ] : [
                "tab q w e r t y u i o p delete",
                "language a s d f g h j k l return",
                "shift z x c v b n m ， 。 shift",
                "emoji 123 dictate space 123 dismiss"
            ]).map { $0.split(separator: " ").map(String.init) }
            XCTAssertEqual(rowKeys, expectedRows)
            // Keycap positions measured on iPadOS 27.2, relative to the first row.
            let reference: [CGFloat: [CGFloat]] = [
                834: [92, 112, 141.5, 218.5, 408, 55.5],
                1210: [135, 163.5, 206.5, 302.5, 620.5, 74],
                1032: [113, 129, 164.5, 305.5, 419.5, 61],
                1376: [151, 173, 220.5, 407, 560.5, 79],
                1408: [126.5, 182, 216, 349, 728, 88]
            ]
            if let expected = reference[width] {
                let actual = try [frame("q").minX, frame("a").minX, frame("z").minX,
                                  frame("space").minX, frame("space").width, frame("q").height]
                for (x, target) in zip(actual, expected) {
                    XCTAssertEqual(x, target, accuracy: 1.5, "width \(width)")
                }
            }
            if wide {
                try XCTAssertEqual(frame("1").height, landscape ? 59 : 45.5, accuracy: 0.5)
                try XCTAssertEqual(frame("1").minY, frame("delete").minY)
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
