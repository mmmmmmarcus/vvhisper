import UIKit

/// Paint only. No layout, typography, hit-test or interaction values belong here.
struct KeyboardSkin: Decodable {
    struct Stop: Decodable {
        let position: Double
        let color: String
    }
    struct Gradients: Decodable {
        let key, function, action: [Stop]
        var valid: Bool {
            [key, function, action].allSatisfy { stops in
                (2...8).contains(stops.count) && stops.first?.position == 0 && stops.last?.position == 1
                && stops.allSatisfy { $0.position.isFinite && (0...1).contains($0.position) && KeyboardSkin.validColor($0.color) }
                && zip(stops, stops.dropFirst()).allSatisfy { $0.position < $1.position }
            }
        }
    }
    static func validColor(_ value: String) -> Bool { value.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil }
    static func uiColor(_ value: String) -> UIColor {
        let hex = UInt32(value.dropFirst(), radix: 16) ?? 0
        return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    struct Palette: Decodable {
        let background, key, function, action, text, actionText, border: String
        var gradients: Gradients? = nil
        var finish: KeyboardSkinFinish? = nil
        var valid: Bool {
            (finish == nil || (finish?.valid == true && gradients != nil)) && (gradients?.valid ?? true) && [background, key, function, action, text, actionText, border].allSatisfy {
                $0.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil
            }
        }
    }
    struct Surface: Decodable {
        let radius: Double
        let borderWidth: Double
        var pillRadius: Double? = nil
        var valid: Bool { (pillRadius.map { $0.isFinite && (0...24).contains($0) } ?? true) && radius.isFinite && (0...24).contains(radius) && borderWidth.isFinite && (0...2).contains(borderWidth) }
    }
    let id, name: String
    let light, dark: Palette?
    let surface: Surface?
    static let native = KeyboardSkin(id: "native", name: "System", light: nil, dark: nil, surface: nil)
    var valid: Bool {
        if id == "native" { return light == nil && dark == nil && surface == nil }
        return id.range(of: "^[a-z][a-z0-9-]{0,47}$", options: .regularExpression) != nil && !name.isEmpty && name.count <= 60
            && light?.valid == true && dark?.valid == true && surface?.valid == true
    }
    struct Catalog: Decodable { let schemaVersion: Int; let skins: [KeyboardSkin] }
    static func decode(_ data: Data) -> [KeyboardSkin] {
        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: data), [1, 2, 3].contains(catalog.schemaVersion),
              catalog.schemaVersion >= 2 || catalog.skins.allSatisfy({ $0.light?.gradients == nil && $0.dark?.gradients == nil && $0.surface?.pillRadius == nil }),
              catalog.schemaVersion == 3 || catalog.skins.allSatisfy({ $0.light?.finish == nil && $0.dark?.finish == nil }),
              !catalog.skins.isEmpty, catalog.skins.count <= 32,
              catalog.skins.allSatisfy(\.valid), catalog.skins.contains(where: { $0.id == "native" }),
              Set(catalog.skins.map(\.id)).count == catalog.skins.count else { return [.native] }
        return catalog.skins
    }
    static let catalog: [KeyboardSkin] = {
        guard let url = Bundle.main.url(forResource: "KeyboardSkins", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [.native] }
        return decode(data)
    }()
    static func find(_ id: String) -> KeyboardSkin { catalog.first { $0.id == id } ?? .native }
    func palette(_ traits: UITraitCollection) -> Palette? {
        // Preserve platform accessibility contrast rather than guessing at author colors.
        guard traits.accessibilityContrast != .high else { return nil }
        return traits.userInterfaceStyle == .dark ? dark : light
    }
    /// Native auxiliary controls follow the painted surface, even when a skin
    /// deliberately stays light inside a dark host. Key traits stay unchanged.
    func auxiliaryStyle(_ traits: UITraitCollection) -> UIUserInterfaceStyle {
        guard let palette = palette(traits) else { return .unspecified }
        let hex = UInt32(palette.background.dropFirst(), radix: 16) ?? 0
        let brightness = 0.299 * Double((hex >> 16) & 255) + 0.587 * Double((hex >> 8) & 255) + 0.114 * Double(hex & 255)
        return brightness >= 128 ? .light : .dark
    }
    func surface(_ traits: UITraitCollection) -> Surface? {
        guard let palette = palette(traits), let surface else { return nil }
        return Surface(radius: palette.finish?.radius ?? surface.radius, borderWidth: surface.borderWidth, pillRadius: surface.pillRadius)
    }
    func color(_ field: KeyPath<Palette, String>, traits: UITraitCollection, fallback: UIColor) -> UIColor {
        guard let palette = palette(traits), let value = UInt32(palette[keyPath: field].dropFirst(), radix: 16) else { return fallback }
        return UIColor(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                       blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

/// Each process owns its selected paint. Changing it never rebuilds the keyboard.
@MainActor enum KeyboardSkinPaint {
    static var selected = KeyboardSkin.native
    static func color(_ field: KeyPath<KeyboardSkin.Palette, String>, fallback: UIColor) -> UIColor {
        UIColor { traits in selected.color(field, traits: traits, fallback: fallback.resolvedColor(with: traits)) }
    }
    static var text: UIColor { color(\.text, fallback: .label) }
    static var background: UIColor {
        UIColor { traits in
            guard let palette = selected.palette(traits) else { return .clear }
            guard let stripes = palette.finish?.stripes else { return KeyboardSkin.uiColor(palette.background) }
            let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: stripes.spacing)).image { context in
                KeyboardSkin.uiColor(palette.background).setFill(); context.cgContext.fill(CGRect(x: 0, y: 0, width: 4, height: stripes.spacing))
                KeyboardSkin.uiColor(stripes.color).withAlphaComponent(stripes.opacity).setFill(); context.cgContext.fill(CGRect(x: 0, y: 0, width: 4, height: stripes.width))
            }
            return UIColor(patternImage: image)
        }
    }
}

/// One bounded paint layer, shared by keyboard controls and Settings previews.
/// It owns no view, layout constraints, events or accessibility elements.
@MainActor final class KeyboardSkinGloss: CAGradientLayer {
    func configure(skin: KeyboardSkin, traits: UITraitCollection, role: KeyPath<KeyboardSkin.Gradients, [KeyboardSkin.Stop]>, bounds: CGRect, radius: CGFloat, suppressed: Bool = false) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        name = "keyboard.skin.gloss"
        let palette = skin.palette(traits)
        if let finish = palette?.finish, let palette, !bounds.isEmpty {
            let action = role == \KeyboardSkin.Gradients.action
            let image = finish.image(palette: palette, action: action, function: role == \KeyboardSkin.Gradients.function, size: bounds.size, radius: radius, borderWidth: skin.surface?.borderWidth ?? 0, scale: traits.displayScale)
            frame = bounds.insetBy(dx: -KeyboardSkinFinish.margin, dy: -KeyboardSkinFinish.margin)
            colors = nil; locations = nil; contents = image.cgImage; contentsScale = image.scale
            cornerRadius = 0; masksToBounds = false
            isHidden = suppressed
            CATransaction.commit(); return
        }
        contents = nil
        frame = bounds; cornerRadius = radius; cornerCurve = .continuous; masksToBounds = true
        startPoint = CGPoint(x: 0.5, y: 0); endPoint = CGPoint(x: 0.5, y: 1)
        let stops = skin.palette(traits)?.gradients?[keyPath: role]
        colors = stops?.map { KeyboardSkin.uiColor($0.color).cgColor }
        locations = stops?.map { NSNumber(value: $0.position) }
        isHidden = stops == nil || suppressed
        CATransaction.commit()
    }
}
