import XCTest
import UIKit
@testable import vvhisper

@MainActor
final class CandidatePanelTests: XCTestCase {
    func testExpansionTargetCoversTrailing56PointsAndAnimationCanBeInterrupted() throws {
        let panel = CandidatePanel(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        panel.show([.init(text: "走查", identifier: "candidate.0", action: .choose(0))], hasMore: false)
        panel.layoutIfNeeded()
        let button = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "candidate.expand" } as? UIButton)
        XCTAssertEqual(button.frame.size, CGSize(width: 56, height: 44))
        XCTAssertEqual(button.accessibilityLabel, "Show all candidates")
        for point in [CGPoint(x: 265, y: 2), CGPoint(x: 318, y: 42)] {
            XCTAssertTrue(panel.hitTest(point, with: nil) === button)
        }
        button.sendActions(for: .touchUpInside)
        XCTAssertTrue(panel.isExpanded)
        XCTAssertEqual(button.accessibilityLabel, "Collapse candidates")
        button.sendActions(for: .touchUpInside)
        XCTAssertFalse(panel.isExpanded)
        panel.isHidden = true
        let collection = try XCTUnwrap(descendants(panel).first { $0 is UICollectionView } as? UICollectionView)
        XCTAssertEqual(collection.alpha, 1)
        XCTAssertEqual(collection.transform, .identity)
        panel.setPending(true)
        XCTAssertFalse(button.isEnabled)
    }

    func testOnlyCollapsedInkMovesAndOldTargetEdgesStillActivate() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true }
        window.overrideUserInterfaceStyle = .light
        let panel = CandidatePanel(frame: CGRect(x: 0, y: 10, width: 320, height: 44))
        window.addSubview(panel)
        panel.headerHeight = 44
        let words = ["k", "看"]
        panel.show(words.enumerated().map { .init(text: $0.element, identifier: "candidate.\($0.offset)", action: .choose($0.offset)) }, hasMore: false)
        var selections: [String] = []
        panel.onSelect = { selections.append($0.text) }

        // Compare actual composited pixels, not layout frames or the transform
        // used to implement the lift. Reference controls use stock centering.
        func raster(_ view: UIView, rect: CGRect, shift: CGFloat = 0) -> Data {
            let format = UIGraphicsImageRendererFormat(); format.scale = 2; format.opaque = true
            return UIGraphicsImageRenderer(size: rect.size, format: format).pngData { context in
                UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: rect.size))
                context.cgContext.translateBy(x: -rect.minX, y: shift - rect.minY)
                view.layer.render(in: context.cgContext)
            }
        }
        // Give the references the same trait environment and solid backdrop.
        panel.backgroundColor = .white
        func check(_ control: UIControl, at rect: CGRect, against reference: UIControl, shift: CGFloat) {
            reference.frame = panel.convert(rect, to: window)
            window.addSubview(reference); reference.layoutIfNeeded()
            defer { reference.removeFromSuperview() }
            XCTAssertEqual(control.convert(control.bounds, to: panel), rect)
            // UIKit supplies the AX frame for these controls. Compare with an
            // unmodified peer, including on test hosts without an AX client.
            XCTAssertEqual(control.accessibilityFrame, reference.accessibilityFrame)
            XCTAssertEqual(control.isAccessibilityElement, reference.isAccessibilityElement)
            for y in [rect.minY + 0.5, rect.maxY - 0.5] {
                XCTAssertTrue(panel.hitTest(CGPoint(x: rect.midX, y: y), with: nil) === control)
            }
            XCTAssertTrue(raster(panel, rect: rect) == raster(reference, rect: reference.bounds, shift: shift),
                          "Unexpected ink for \(control.accessibilityIdentifier ?? "control") at offset \(shift)")
        }
        for expanded in [false, true, false] {
            panel.frame.size.height = expanded ? 132 : 44
            panel.setExpanded(expanded); panel.layoutIfNeeded()
            let shift: CGFloat = expanded ? 0 : -2
            var x: CGFloat = 2
            for (index, word) in words.enumerated() {
                let id = "candidate.\(index)"
                let control = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == id } as? CandidateButton)
                let reference = CandidateButton(title: word, identifier: id, isDefault: index == 0)
                let rect = CGRect(x: x, y: 0, width: reference.intrinsicContentSize.width, height: 44)
                check(control, at: rect, against: reference, shift: shift)
                XCTAssertEqual(control.accessibilityTraits.contains(.selected), index == 0)
                let hit = try XCTUnwrap(panel.hitTest(CGPoint(x: rect.midX, y: 43.5), with: nil) as? UIControl)
                if index == 0 { hit.sendActions(for: .touchUpInside) }
                else { XCTAssertTrue(control.accessibilityActivate()) }
                x = rect.maxX + 6
            }
            let arrow = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "candidate.expand" } as? UIButton)
            let reference = UIButton(type: .system); reference.tintColor = .label
            reference.setImage(UIImage(systemName: expanded ? "chevron.up" : "chevron.down",
                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)), for: .normal)
            check(arrow, at: CGRect(x: 264, y: 0, width: 56, height: 44), against: reference, shift: shift)
        }
        XCTAssertEqual(selections, words + words + words)

        // The English layout formerly lifted the label itself. Its centered
        // reference plus the shared artwork offset must still total exactly -2.
        let english = ["hel", "hello", "help"]
        panel.frame.size.width = 330
        panel.show(english.map { .init(text: $0, identifier: $0, action: .english($0)) }, hasMore: false, english: true)
        panel.layoutIfNeeded()
        for (i, word) in english.enumerated() {
            let control = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == word } as? CandidateButton)
            let reference = CandidateButton(title: word, identifier: word, isDefault: false, english: true, separator: i > 0)
            let rect = CGRect(x: CGFloat(i) * 110, y: 0, width: 110, height: 44)
            // Use an independently centered reference: a second per-label
            // translation must fail even if both controls share the same class.
            reference.bounds.size = rect.size; reference.layoutIfNeeded()
            let referenceLabel = try XCTUnwrap(descendants(reference).compactMap { $0 as? UILabel }.first)
            XCTAssertEqual(referenceLabel.frame.midY, reference.bounds.midY)
            check(control, at: rect, against: reference, shift: -2)
        }
    }

    func testEnglishUsesEqualSlotsWithoutExpansionOrImplicitSpaceSelection() throws {
        let panel = CandidatePanel(frame: CGRect(x: 0, y: 0, width: 330, height: 42))
        panel.show(["hel", "hello", "help"].map { .init(text: $0, identifier: $0, action: .english($0)) }, hasMore: false, english: true)
        panel.layoutIfNeeded(); panel.setExpanded(true); XCTAssertFalse(panel.isExpanded)
        let list = try XCTUnwrap(descendants(panel).compactMap { $0 as? UICollectionView }.first)
        XCTAssertEqual(list.frame.width, 330); XCTAssertFalse(list.isScrollEnabled)
        for i in 0..<3 {
            let rect = try XCTUnwrap(list.layoutAttributesForItem(at: .init(item: i, section: 0))).frame
            XCTAssertEqual(rect.width, 110); XCTAssertEqual(rect.minX, CGFloat(i) * 110)
        }
        XCTAssertTrue(try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "candidate.expand" }).isHidden)
        XCTAssertFalse(try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "hel" }).accessibilityTraits.contains(.selected))
    }
    private func descendants(_ view: UIView) -> [UIView] { view.subviews.flatMap { [$0] + descendants($0) } }
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    func testVariableWidthRowsWrapWithoutOverlapAndStripScrollsHorizontally() throws {
        let layout = CandidateLayout()
        let collection = UICollectionView(frame: CGRect(x: 0, y: 0, width: 190, height: 180), collectionViewLayout: layout)
        layout.widths = [34, 52, 88, 34, 400, 52]
        layout.prepare()
        XCTAssertGreaterThan(layout.collectionViewContentSize.width, collection.bounds.width)
        XCTAssertEqual(layout.collectionViewContentSize.height, 42)
        layout.expanded = true; layout.prepare()
        XCTAssertEqual(layout.collectionViewContentSize.width, collection.bounds.width)
        let frames = try (0..<6).map { index in
            try XCTUnwrap(layout.layoutAttributesForItem(at: IndexPath(item: index, section: 0))).frame
        }
        XCTAssertEqual(frames[0].minX, 2)
        XCTAssertEqual(frames[0].width, 34)
        XCTAssertEqual(frames[1].width, 52)
        XCTAssertEqual(frames[4].width, 186)
        for (index, frame) in frames.enumerated() {
            XCTAssertLessThanOrEqual(frame.maxX, 188)
            for other in frames.dropFirst(index + 1) { XCTAssertFalse(frame.intersects(other)) }
        }
        XCTAssertGreaterThan(frames.last!.minY, 0)
    }

    func testCollapsedCandidatesDoNotCoverTheTopEdgeOfLandscapeKeys() async throws {
        let oldLanguage = KeyboardLanguage.load(), oldMode = KeyboardLayoutMode.load()
        KeyboardLanguage.chinese.save(); KeyboardLayoutMode.full.save()
        defer { oldLanguage.save(); oldMode.save() }
        for width in [CGFloat(740), CGFloat(900)] {
            await withCheckedContinuation { continuation in
                PinyinEngine.shared.perform(.clear) { _ in continuation.resume() }
            }
            let keyboard = KeyboardViewController()
            keyboard.testingDocumentProxy = TextViewProxy("", selection: NSRange(location: 0, length: 0))
            keyboard.testingLandscape = true
            keyboard.loadViewIfNeeded()
            keyboard.view.frame = CGRect(x: 0, y: 0, width: width, height: 290)
            keyboard.viewDidLayoutSubviews(); keyboard.view.layoutIfNeeded()
            let q = try XCTUnwrap(descendants(keyboard.view).first { $0.accessibilityIdentifier == "keyboard.key.q" } as? KeyControl)
            XCTAssertTrue(q.accessibilityActivate())
            let panel = try XCTUnwrap(descendants(keyboard.view).first { $0 is CandidatePanel } as? CandidatePanel)
            try await waitUntil { !panel.isHidden }
            keyboard.view.layoutIfNeeded()
            let top = q.convert(CGPoint(x: q.bounds.midX, y: 0.5), to: keyboard.view)
            XCTAssertTrue(keyboard.view.hitTest(top, with: nil) === q, "Candidate strip must not cover a letter at width \(width)")
            keyboard.viewWillDisappear(false)
        }
    }

    func testExpandedPanelSelectsActualCandidateAndKeepsBottomKeysAvailable() async throws {
        let oldLanguage = KeyboardLanguage.load(), oldMode = KeyboardLayoutMode.load()
        KeyboardLanguage.chinese.save(); KeyboardLayoutMode.full.save()
        let keyboard = KeyboardViewController()
        let proxy = TextViewProxy("", selection: NSRange(location: 0, length: 0))
        keyboard.testingDocumentProxy = proxy
        keyboard.loadViewIfNeeded(); keyboard.applyKeyboardPreferences(KeyboardPreferences())
        keyboard.view.frame = CGRect(x: 0, y: 0, width: 466, height: 280)
        keyboard.viewDidLayoutSubviews(); keyboard.view.layoutIfNeeded()
        defer { keyboard.viewWillDisappear(false); oldLanguage.save(); oldMode.save() }
        func key(_ value: String) throws -> KeyControl {
            try XCTUnwrap(descendants(keyboard.view).first { $0.accessibilityIdentifier == "keyboard.key.\(value)" } as? KeyControl)
        }
        for letter in "shi" { XCTAssertTrue(try key(String(letter)).accessibilityActivate()) }
        let panel = try XCTUnwrap(descendants(keyboard.view).first { $0 is CandidatePanel } as? CandidatePanel)
        try await waitUntil { proxy.editor.text == "shi" && self.descendants(panel).contains { $0.accessibilityIdentifier == "candidate.0" } }
        let shortcuts = try XCTUnwrap(descendants(keyboard.view).first { $0.accessibilityIdentifier == "keyboard.input-helpers" })
        XCTAssertTrue(shortcuts.isHidden)
        keyboard.view.layoutIfNeeded()
        XCTAssertEqual(panel.frame.minX, 0)
        XCTAssertNil(descendants(keyboard.view).first { $0 is GesturePill })
        let first = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "candidate.0" })
        XCTAssertTrue(first.accessibilityTraits.contains(.selected))
        func capture(_ name: String) throws {
            let image = UIGraphicsImageRenderer(bounds: keyboard.view.bounds).image { context in
                UIColor.systemGray5.setFill(); context.fill(keyboard.view.bounds)
                keyboard.view.layer.render(in: context.cgContext)
            }
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try image.pngData()?.write(to: directory.appendingPathComponent(name + ".png"))
        }
        try capture("candidates-collapsed")
        let spelling = proxy.editor.text
        panel.setExpanded(true)
        keyboard.viewDidLayoutSubviews(); keyboard.view.layoutIfNeeded(); panel.layoutIfNeeded()
        let collection = try XCTUnwrap(descendants(panel).first { $0 is UICollectionView } as? UICollectionView)
        // Emoji suggestions can make the first page exceed nine items before
        // the asynchronous absolute-index batch needed below has arrived.
        try await waitUntil { collection.numberOfItems(inSection: 0) > 18 }
        try capture("candidates-expanded")
        XCTAssertEqual(proxy.editor.text, spelling)
        XCTAssertNotNil(proxy.editor.markedTextRange)
        let a = try key("a")
        let aPoint = a.convert(CGPoint(x: a.bounds.midX, y: a.bounds.midY), to: keyboard.view)
        XCTAssertFalse(keyboard.view.hitTest(aPoint, with: nil) is KeyControl)
        XCTAssertNil(descendants(keyboard.view).first { $0 is GesturePill })
        let space = try key("space")
        let spacePoint = space.convert(CGPoint(x: space.bounds.midX, y: space.bounds.midY), to: keyboard.view)
        XCTAssertTrue(keyboard.view.hitTest(spacePoint, with: nil) === space)
        collection.scrollToItem(at: IndexPath(item: 18, section: 0), at: .centeredVertically, animated: false)
        collection.layoutIfNeeded()
        let selected = try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier == "candidate.absolute.18" } as? CandidateButton)
        let expected = selected.accessibilityLabel
        XCTAssertTrue(selected.accessibilityActivate())
        try await waitUntil { proxy.editor.markedTextRange == nil }
        XCTAssertEqual(proxy.editor.text, expected)
        XCTAssertFalse(panel.isExpanded)
        XCTAssertTrue(panel.isHidden)
        XCTAssertTrue(shortcuts.isHidden, "Letter pages keep shortcuts hidden after committing")
        keyboard.view.layoutIfNeeded()
        XCTAssertTrue(keyboard.view.hitTest(aPoint, with: nil) === a)
    }

    func testAppendingDoesNotResetScrollAndClearCollapsesPanel() throws {
        let panel = CandidatePanel(frame: CGRect(x: 0, y: 0, width: 320, height: 42))
        let candidates = (0..<50).map { PinyinCandidates.Candidate(text: "候选\($0)", identifier: "candidate.\($0)", action: .chooseAbsolute($0)) }
        panel.show(Array(candidates.prefix(20)), hasMore: false)
        panel.layoutIfNeeded()
        let collection = try XCTUnwrap(descendants(panel).first { $0 is UICollectionView } as? UICollectionView)
        collection.layoutIfNeeded(); collection.contentOffset.x = 150
        panel.show(candidates, hasMore: false, appending: true)
        XCTAssertEqual(collection.contentOffset.x, 150, accuracy: 0.1)
        panel.setExpanded(true)
        XCTAssertTrue(panel.isExpanded)
        panel.show([], hasMore: false)
        XCTAssertFalse(panel.isExpanded)
        XCTAssertEqual(collection.numberOfItems(inSection: 0), 0)
    }
}
