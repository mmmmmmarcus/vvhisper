import UIKit

/// Bounded decorative paint from Figma. These values never participate in layout.
struct KeyboardSkinFinish: Decodable, Hashable {
    struct Stripes: Decodable, Hashable {
        let color: String
        let opacity, spacing, width: Double
        var valid: Bool { KeyboardSkin.validColor(color) && KeyboardSkinFinish.unit(opacity) && (2...16).contains(spacing) && (0.25...2).contains(width) && width < spacing }
    }
    struct Shadow: Decodable, Hashable {
        let color: String
        let opacity, blur, y: Double
        var valid: Bool { KeyboardSkin.validColor(color) && KeyboardSkinFinish.unit(opacity) && (0...4).contains(blur) && (0...4).contains(y) }
    }
    struct Radial: Decodable, Hashable {
        let color: String
        let centerY, radiusX, radiusY, start, end: Double
        var valid: Bool { KeyboardSkin.validColor(color) && KeyboardSkinFinish.unit(centerY) && (0.1...2).contains(radiusX) && (0.1...2).contains(radiusY) && KeyboardSkinFinish.unit(start) && KeyboardSkinFinish.unit(end) && start < end }
    }
    struct Highlight: Decodable, Hashable {
        let opacity, inset, height: Double
        var valid: Bool { KeyboardSkinFinish.unit(opacity) && (0...4).contains(inset) && (0.1...1).contains(height) }
    }
    let radius, borderOpacity: Double
    let stripes: Stripes
    let keyShadow, actionShadow, innerHighlight: Shadow
    let actionRadial: Radial
    let actionHighlight: Highlight
    let retainWhileRecording, emphasizeReturn: Bool
    var valid: Bool { (0...24).contains(radius) && Self.unit(borderOpacity) && stripes.valid && keyShadow.valid && actionShadow.valid && innerHighlight.valid && actionRadial.valid && actionHighlight.valid }
    private static func unit(_ value: Double) -> Bool { value.isFinite && (0...1).contains(value) }
    static let margin: CGFloat = 8

    @MainActor private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>(); cache.countLimit = 192; cache.totalCostLimit = 24 * 1024 * 1024; return cache
    }()

    @MainActor func image(palette: KeyboardSkin.Palette, action: Bool, function: Bool = false, size: CGSize, radius: CGFloat, borderWidth: Double, scale: CGFloat) -> UIImage {
        let stops = action ? palette.gradients?.action : function ? palette.gradients?.function : palette.gradients?.key
        let scale = max(1, scale)
        let key = "\(hashValue)/\(action)/\(function)/\(size)/\(radius)/\(borderWidth)/\(scale)/\(palette.key)/\(palette.action)/\(palette.border)/\(stops?.map { "\($0.position):\($0.color)" }.joined() ?? "")" as NSString
        if let image = Self.cache.object(forKey: key) { return image }
        let margin = Self.margin
        let format = UIGraphicsImageRendererFormat(); format.scale = scale; format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin), format: format).image { output in
            let c = output.cgContext
            let rect = CGRect(origin: CGPoint(x: margin, y: margin), size: size)
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            let shadow = action ? actionShadow : keyShadow
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: shadow.y), blur: shadow.blur, color: KeyboardSkin.uiColor(shadow.color).withAlphaComponent(shadow.opacity).cgColor)
            c.setFillColor(KeyboardSkin.uiColor(action ? palette.action : function ? palette.function : palette.key).cgColor); c.addPath(path); c.fillPath()
            c.restoreGState()
            c.saveGState(); c.addPath(path); c.clip()
            if action {
                let radial = actionRadial
                let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [KeyboardSkin.uiColor(radial.color).cgColor, KeyboardSkin.uiColor(palette.action).cgColor] as CFArray, locations: [radial.start, radial.end])!
                c.saveGState(); c.translateBy(x: rect.midX, y: rect.minY + rect.height * radial.centerY)
                c.scaleBy(x: rect.width * radial.radiusX, y: rect.height * radial.radiusY)
                c.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]); c.restoreGState()
                let shine = actionHighlight
                let shineRect = CGRect(x: rect.minX + shine.inset, y: rect.minY + shine.inset, width: max(0, rect.width - 2 * shine.inset), height: max(0, rect.height * shine.height))
                c.saveGState(); c.addPath(CGPath(roundedRect: shineRect, cornerWidth: min(shineRect.width, shineRect.height) / 2, cornerHeight: min(shineRect.width, shineRect.height) / 2, transform: nil)); c.clip()
                let shineGradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor.white.withAlphaComponent(shine.opacity).cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
                c.drawLinearGradient(shineGradient, start: CGPoint(x: 0, y: shineRect.minY), end: CGPoint(x: 0, y: shineRect.maxY), options: []); c.restoreGState()
            } else if let stops {
                let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: stops.map { KeyboardSkin.uiColor($0.color).cgColor } as CFArray, locations: stops.map { CGFloat($0.position) })!
                c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY), options: [])
            }
            if borderWidth > 0 {
                c.addPath(CGPath(roundedRect: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2), cornerWidth: max(0, radius - borderWidth / 2), cornerHeight: max(0, radius - borderWidth / 2), transform: nil))
                c.setLineWidth(borderWidth); c.setStrokeColor(KeyboardSkin.uiColor(palette.border).withAlphaComponent(borderOpacity).cgColor); c.strokePath()
            }
            if !action {
                // Shadow from the outside ring falls inside the clipped key,
                // reproducing Figma's white inner highlight without changing its bounds.
                c.setShadow(offset: CGSize(width: 0, height: innerHighlight.y), blur: innerHighlight.blur, color: KeyboardSkin.uiColor(innerHighlight.color).withAlphaComponent(innerHighlight.opacity).cgColor)
                let ring = CGMutablePath(); ring.addRect(rect.insetBy(dx: -20, dy: -20)); ring.addPath(path)
                c.addPath(ring); c.setFillColor(KeyboardSkin.uiColor(innerHighlight.color).cgColor); c.drawPath(using: .eoFill)
            }
            c.restoreGState()
        }
        Self.cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * scale * scale * 4))
        return image
    }
}
