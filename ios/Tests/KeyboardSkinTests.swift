import XCTest
import UIKit
@testable import vvhisper

final class KeyboardSkinTests: XCTestCase {
    private var custom: KeyboardSkin {
        let light = KeyboardSkin.Palette(background: "#EEEEEE", key: "#F1EEDD", function: "#DDDDDD", action: "#111111", text: "#222222", actionText: "#FFFFFF", border: "#555555")
        let dark = KeyboardSkin.Palette(background: "#111111", key: "#333333", function: "#444444", action: "#FFFFFF", text: "#EEEEEE", actionText: "#111111", border: "#AAAAAA")
        return KeyboardSkin(id: "test", name: "Test", light: light, dark: dark, surface: .init(radius: 18, borderWidth: 2))
    }
    func testLegacySettingsAndUnknownSkinFallback() throws {
        let old = try JSONDecoder().decode(KeyboardPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(old.skinID, "native")
        let value = KeyboardPreferences(hapticStrength: 0.82, mixedTypingEnabled: true, skinID: "future-skin")
        XCTAssertEqual(try JSONDecoder().decode(KeyboardPreferences.self, from: JSONEncoder().encode(value)), value)
        XCTAssertEqual(KeyboardSkin.find(value.skinID).id, "native")
        XCTAssertEqual(KeyboardSkin.decode(Data("{}".utf8)).first?.id, "native")
    }
    func testHostAppearanceAndAccessibilityFallback() {
        XCTAssertEqual(custom.palette(UITraitCollection(userInterfaceStyle: .light))?.key, "#F1EEDD")
        XCTAssertEqual(custom.palette(UITraitCollection(userInterfaceStyle: .dark))?.key, "#333333")
        XCTAssertNil(custom.palette(UITraitCollection(accessibilityContrast: .high)))
    }
    @MainActor func testPaintChangesNeverMoveKeysOrTheirHitTargets() {
        defer { KeyboardSkinPaint.selected = .native }
        let key = KeyControl(frame: CGRect(x: 20, y: 40, width: 32, height: 46))
        key.value = "a"; key.nativeRadius = 6; key.label.text = "a"; key.label.font = .systemFont(ofSize: 21)
        key.layoutIfNeeded()
        let frame = key.frame, font = key.label.font, labelFrame = key.label.frame
        let before = [CGPoint(x: 0, y: 0), CGPoint(x: 16, y: 23), CGPoint(x: 31, y: 45)].map { key.point(inside: $0, with: nil) }
        KeyboardSkinPaint.selected = custom
        key.applySkin(); key.layoutIfNeeded()
        XCTAssertEqual(key.frame, frame); XCTAssertEqual(key.label.frame, labelFrame); XCTAssertEqual(key.label.font, font)
        XCTAssertEqual(key.layer.backgroundColor, custom.color(\.key, traits: key.traitCollection, fallback: .red).cgColor)
        XCTAssertEqual(key.layer.cornerRadius, 16); XCTAssertEqual(key.layer.borderWidth, 2)
        XCTAssertEqual([CGPoint(x: 0, y: 0), CGPoint(x: 16, y: 23), CGPoint(x: 31, y: 45)].map { key.point(inside: $0, with: nil) }, before)
        key.dictationFeedback = .cancel
        XCTAssertEqual(key.backgroundColor, UIColor.systemRed)
        KeyboardSkinPaint.selected = .native; key.dictationFeedback = nil; key.applySkin()
        XCTAssertEqual(key.layer.cornerRadius, 6); XCTAssertEqual(key.layer.borderWidth, 0)
    }
    @MainActor func testPickerPreservesOtherPreferences() {
        var stored = KeyboardPreferences(hapticStrength: 0.82, mixedTypingEnabled: true, skinID: "missing")
        let picker = KeyboardSkinSettingsViewController(load: { stored }, save: { stored = $0 })
        picker.loadViewIfNeeded(); picker.tableView(picker.tableView, didSelectRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(stored.skinID, "native"); XCTAssertEqual(stored.hapticStrength, 0.82); XCTAssertTrue(stored.mixedTypingEnabled)
    }
    func testAquaCatalogAndMalformedGradients() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "KeyboardSkins", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let skin = try XCTUnwrap(KeyboardSkin.decode(data).first { $0.id == "aqua" })
        XCTAssertEqual(skin.light?.gradients?.key.count, 3)
        XCTAssertEqual(skin.dark?.gradients?.action.last?.color, "#000000")
        XCTAssertEqual(skin.dark?.background, skin.light?.background)
        XCTAssertEqual(skin.dark?.finish, skin.light?.finish)
        XCTAssertEqual(skin.surface?.pillRadius, 24)
        XCTAssertEqual(skin.light?.finish?.stripes.spacing, 4)
        XCTAssertEqual(skin.light?.finish?.radius, 11)
        XCTAssertTrue(skin.light?.finish?.emphasizeReturn == true)
        var catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        catalog["schemaVersion"] = 1
        XCTAssertEqual(KeyboardSkin.decode(try JSONSerialization.data(withJSONObject: catalog)).count, 1)
        let malformed = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "0.5435211062", with: "1.5")
        XCTAssertEqual(KeyboardSkin.decode(Data(malformed.utf8)).count, 1)
    }
    @MainActor func testSilverBackgroundStripesStaySubtleAndOpaqueInBothModes() throws {
        defer { KeyboardSkinPaint.selected = .native }
        KeyboardSkinPaint.selected = KeyboardSkin.find("aqua")
        for style: UIUserInterfaceStyle in [.light, .dark] {
            let format = UIGraphicsImageRendererFormat(); format.scale = 1
            let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 8), format: format).image { output in
                KeyboardSkinPaint.background.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).setFill()
                output.cgContext.fill(CGRect(x: 0, y: 0, width: 4, height: 8))
            }
            var pixels = [UInt8](repeating: 0, count: 4 * 8 * 4)
            let cgImage = try XCTUnwrap(image.cgImage)
            pixels.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: 4, height: 8, bitsPerComponent: 8, bytesPerRow: 16,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 4, height: 8))
            }
            let gray = stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] }
            XCTAssertGreaterThanOrEqual(gray.min()!, 220)
            XCTAssertLessThanOrEqual(gray.max()!, 235)
            XCTAssertGreaterThan(gray.max()! - gray.min()!, 5)
            for alpha in stride(from: 3, to: pixels.count, by: 4) { XCTAssertEqual(pixels[alpha], 255) }
        }
    }

    @MainActor func testAquaGlossYieldsToVoiceAndSemanticFeedback() throws {
        defer { KeyboardSkinPaint.selected = .native }
        KeyboardSkinPaint.selected = KeyboardSkin.find("aqua")
        XCTAssertEqual(KeyboardSkinPaint.selected.id, "aqua")
        let key = KeyControl(frame: CGRect(x: 0, y: 0, width: 80, height: 43))
        key.value = "return"; key.applySkin()
        XCTAssertTrue(key.usesActionPaint); XCTAssertFalse(key.isPrimaryAction)
        XCTAssertFalse(key.skinGloss.isHidden); XCTAssertEqual(key.skinGloss.contents != nil, true)
        XCTAssertEqual(key.layer.cornerRadius, 21.5)
        key.dictationFeedback = .cancel
        XCTAssertTrue(key.skinGloss.isHidden); XCTAssertEqual(key.backgroundColor, .systemRed)
        key.dictationFeedback = nil; key.isPrimaryAction = false
        key.quietFeedback.setRecording(true, dimBase: false, mini: false)
        XCTAssertFalse(key.skinGloss.isHidden) // The authored bevel remains during recording.
        key.applySkin(); XCTAssertFalse(key.skinGloss.isHidden)
        key.quietFeedback.setRecording(false, dimBase: false, mini: false)
        XCTAssertFalse(key.skinGloss.isHidden)
        key.skinGloss.configure(skin: KeyboardSkinPaint.selected, traits: UITraitCollection(accessibilityContrast: .high), role: \.key, bounds: key.bounds, radius: 8.5)
        XCTAssertTrue(key.skinGloss.isHidden)
    }
    @MainActor func testAquaPickerAndFullKeyboardGeometry() throws {
        let savedMode = UserDefaults.standard.object(forKey: KeyboardLayoutMode.preferenceKey)
        let savedLanguage = UserDefaults.standard.object(forKey: KeyboardLanguage.preferenceKey)
        defer {
            KeyboardSkinPaint.selected = .native
            UserDefaults.standard.set(savedMode, forKey: KeyboardLayoutMode.preferenceKey)
            UserDefaults.standard.set(savedLanguage, forKey: KeyboardLanguage.preferenceKey)
        }
        var stored = KeyboardPreferences(hapticStrength: 0.82, skinID: "native")
        let picker = KeyboardSkinSettingsViewController(load: { stored }, save: { stored = $0 })
        picker.loadViewIfNeeded()
        let index = try XCTUnwrap(KeyboardSkin.catalog.firstIndex { $0.id == "aqua" })
        picker.tableView(picker.tableView, didSelectRowAt: IndexPath(row: index, section: 0))
        XCTAssertEqual(stored.skinID, "aqua"); XCTAssertEqual(stored.hapticStrength, 0.82)
        func descendants(_ view: UIView) -> [UIView] { view.subviews.flatMap { [$0] + descendants($0) } }
        for width: CGFloat in [390, 402, 440, 744] {
            KeyboardLanguage.english.save(); KeyboardLayoutMode.full.save()
            let keyboard = KeyboardViewController()
            let proxy = TextViewProxy("", selection: NSRange(location: 0, length: 0))
            proxy.returnKeyType = .default
            keyboard.testingDocumentProxy = proxy; keyboard.testingLandscape = width == 744; keyboard.testingTablet = false
            keyboard.loadViewIfNeeded()
            let height = KeyboardMetrics(width: width, landscape: width == 744).contentHeight
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: height + 48)
            window.addSubview(keyboard.view); window.isHidden = false
            defer { window.isHidden = true; keyboard.view.removeFromSuperview(); keyboard.viewWillDisappear(false) }
            keyboard.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
            keyboard.applyKeyboardPreferences(KeyboardPreferences(skinID: "native"))
            keyboard.viewDidLayoutSubviews(); keyboard.view.layoutIfNeeded()
            let controls = descendants(keyboard.view).filter { $0 is KeyControl || $0 is KeyboardSwitcherButton }
            let frames = controls.map(\.frame)
            // The host test bundle does not own extension-only assets. Resolve
            // the shipped glyph from the built extension for visual evidence.
            let extensionURL = try XCTUnwrap(Bundle.main.builtInPlugInsURL).appendingPathComponent("vvhisperKeyboard.appex")
            let extensionBundle = try XCTUnwrap(Bundle(url: extensionURL))
            let switcherImage = try XCTUnwrap(UIImage(named: "KeyboardSwitcher", in: extensionBundle, compatibleWith: nil)).withRenderingMode(.alwaysTemplate)
            for button in controls.compactMap({ $0 as? KeyboardSwitcherButton }) {
                button.subviews.compactMap { $0 as? UIImageView }.forEach { $0.image = switcherImage }
            }
            for style: UIUserInterfaceStyle in [.light, .dark] {
                let controls = descendants(keyboard.view).filter { $0 is KeyControl || $0 is KeyboardSwitcherButton }
                window.overrideUserInterfaceStyle = style
                keyboard.applyKeyboardPreferences(stored)
                keyboard.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
                keyboard.viewDidLayoutSubviews(); keyboard.view.layoutIfNeeded()
                for cap in controls.compactMap({ $0 as? KeyControl }) { cap.applySkin() }
                for button in controls.compactMap({ $0 as? KeyboardSwitcherButton }) {
                    button.subviews.compactMap { $0 as? UIImageView }.forEach { $0.image = switcherImage }
                }
                XCTAssertEqual(controls.map(\.frame), frames)
                let cap = try XCTUnwrap(controls.compactMap { $0 as? KeyControl }.first { $0.value == "q" })
                XCTAssertFalse(cap.skinGloss.isHidden)
                XCTAssertTrue(cap.accessibilityActivate()); XCTAssertFalse(proxy.editor.text.isEmpty)
                window.backgroundColor = KeyboardSkinPaint.background.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
                XCTAssertEqual(cap.traitCollection.userInterfaceStyle, style)
                let emoji = try XCTUnwrap(descendants(keyboard.view).first { $0 is EmojiPanel })
                XCTAssertEqual(emoji.traitCollection.userInterfaceStyle, .light)
                XCTAssertEqual(KeyboardSkin.native.auxiliaryStyle(cap.traitCollection), .unspecified)
                if KeyboardSkinPaint.selected.palette(cap.traitCollection)?.finish != nil {
                    XCTAssertNotNil(cap.skinGloss.contents)
                    XCTAssertEqual(cap.layer.cornerRadius, 11, accuracy: 0.01)
                } else {
                    XCTAssertEqual((cap.skinGloss.colors!.first! as! CGColor), KeyboardSkin.uiColor(KeyboardSkinPaint.selected.palette(cap.traitCollection)!.gradients!.key[0].color).cgColor)
                }
                let format = UIGraphicsImageRendererFormat(); format.scale = 1
                let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                let attachment = XCTAttachment(image: image); attachment.name = "aqua-\(Int(width))-\(style == .dark ? "dark" : "light")"; attachment.lifetime = .keepAlways; add(attachment)
                let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("output/aqua-v1")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try image.pngData()?.write(to: folder.appendingPathComponent("\(attachment.name!).png"))
                if width == 390 {
                    keyboard.testingVoiceAvailable = true
                    proxy.returnKeyType = .send
                    XCTAssertTrue(cap.press(at: 0, point: CGPoint(x: cap.bounds.midX, y: cap.bounds.midY)))
                    cap.advancePress(to: 0.4)
                    let hold = try XCTUnwrap(keyboard.testingVoiceCommands.last?.id)
                    XCTAssertTrue(try XCTUnwrap(descendants(keyboard.view).first { $0 is CandidatePanel }).isHidden)
                    let now = Date().addingTimeInterval(0.5)
                    keyboard.receiveVoiceLevel(VoiceLevel(id: hold, value: 0.9, updatedAt: now), at: now)
                    keyboard.view.layoutIfNeeded()
                    for key in controls.compactMap({ $0 as? KeyControl }) where !key.isPrimaryAction { XCTAssertEqual(key.skinGloss.isHidden, KeyboardSkinPaint.selected.palette(key.traitCollection)?.finish?.retainWhileRecording != true) }
                    let zones = try XCTUnwrap(descendants(keyboard.view).first { $0.accessibilityIdentifier == "keyboard.voice-zones" })
                    XCTAssertEqual(zones.traitCollection.userInterfaceStyle, .light)
                    XCTAssertFalse(zones.isHidden)
                    // Capture the target state of the fade without advancing the
                    // host's preference poll, which would replace the fixture skin.
                    let recording = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { ctx in window.layer.render(in: ctx.cgContext) }
                    let evidence = XCTAttachment(image: recording); evidence.name = "aqua-recording-\(style == .dark ? "dark" : "light")"; evidence.lifetime = .keepAlways; add(evidence)
                    try recording.pngData()?.write(to: folder.appendingPathComponent("\(evidence.name!).png"))
                    cap.cancelPress()
                    proxy.returnKeyType = .default
                    func capture(_ state: String) throws {
                        keyboard.view.layoutIfNeeded()
                        let rendered = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                        try rendered.pngData()?.write(to: folder.appendingPathComponent("aqua-\(state)-\(style == .dark ? "dark" : "light").png"))
                    }
                    let clips = try XCTUnwrap(descendants(keyboard.view).first { $0 is ClipPillStrip } as? ClipPillStrip)
                    let candidates = try XCTUnwrap(descendants(keyboard.view).first { $0 is CandidatePanel })
                    let candidatesHidden = candidates.isHidden
                    clips.show([ClipPill(clip: "Meeting notes"), ClipPill(clip: "example.com"), ClipPill(clip: "See you at 10")])
                    clips.isHidden = false; candidates.isHidden = true; clips.layoutIfNeeded()
                    XCTAssertEqual(clips.traitCollection.userInterfaceStyle, .light)
                    try capture("clipboard")
                    clips.isHidden = true; candidates.isHidden = candidatesHidden
                    let numbers = try XCTUnwrap(descendants(keyboard.view).compactMap { $0 as? KeyControl }.first { $0.value == "123" })
                    let shift = try XCTUnwrap(descendants(keyboard.view).compactMap { $0 as? KeyControl }.first { $0.value == "shift" })
                    XCTAssertTrue(numbers.accessibilityActivate()); keyboard.view.layoutIfNeeded()
                    let more = try XCTUnwrap(descendants(keyboard.view).compactMap { $0 as? KeyControl }.first { $0.value == "#+=" })
                    XCTAssertEqual(more.layer.cornerRadius, shift.layer.cornerRadius)
                    XCTAssertEqual(more.bounds.size, shift.bounds.size)
                    try capture("symbols")
                    let letters = try XCTUnwrap(descendants(keyboard.view).compactMap { $0 as? KeyControl }.first { $0.value == "ABC" })
                    XCTAssertTrue(letters.accessibilityActivate()); keyboard.view.layoutIfNeeded()
                    let emojiButton = try XCTUnwrap(descendants(keyboard.view).first { $0.accessibilityIdentifier == "keyboard.key.globe" } as? UIControl)
                    emojiButton.sendActions(for: .touchUpInside); keyboard.view.layoutIfNeeded()
                    XCTAssertFalse(emoji.isHidden); try capture("emoji")
                    let close = try XCTUnwrap(descendants(emoji).first { $0.accessibilityIdentifier == "emoji.close" } as? UIControl)
                    close.sendActions(for: .touchUpInside)
                }
            }
        }
    }

}
