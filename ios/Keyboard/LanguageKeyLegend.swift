import UIKit
#if KEYBOARD_TESTING
@testable import vvhisper
#endif

/// Pure paint inside the original key. The corners stay put; only emphasis changes.
final class LanguageKeyLegend: UIView {
    private let canvas = UIView()
    private let chinese = Glyph("中", corner: CGPoint(x: 0, y: 1))
    private let english = Glyph("EN", corner: CGPoint(x: 1, y: 0))
    private(set) var language: KeyboardLanguage?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas.bounds.size = CGSize(width: 32, height: 28)
        addSubview(canvas)
        canvas.addSubview(chinese); canvas.addSubview(english)
        chinese.center = CGPoint(x: 0, y: 28)
        english.center = CGPoint(x: 32, y: 0)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = max(0, min(1, (bounds.width - 4) / 32, (bounds.height - 4) / 28))
        canvas.center = CGPoint(x: bounds.midX, y: bounds.midY)
        canvas.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    func setLanguage(_ newValue: KeyboardLanguage, animated: Bool,
                     reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled) {
        guard newValue != language else { return }
        language = newValue
        let apply = {
            self.chinese.setActive(newValue == .chinese)
            self.english.setActive(newValue == .english)
        }
        if animated && !reduceMotion {
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut], animations: apply)
        } else {
            for glyph in [chinese, english] {
                glyph.layer.removeAllAnimations()
                glyph.subviews.forEach { $0.layer.removeAllAnimations() }
            }
            UIView.performWithoutAnimation(apply)
        }
    }

    // Crossfade the weights while animating a corner-anchored scale. UILabel.font
    // itself is not animatable. Never transform the UIControl or its hit region.
    private final class Glyph: UIView {
        let primary = UILabel(), secondary = UILabel()
        init(_ text: String, corner: CGPoint) {
            super.init(frame: .zero)
            for (label, weight) in [(primary, UIFont.Weight.semibold), (secondary, .medium)] {
                label.text = text; label.font = .systemFont(ofSize: 15, weight: weight)
                label.textAlignment = corner.x == 0 ? .left : .right
                addSubview(label)
            }
            bounds.size = primary.intrinsicContentSize
            primary.frame = bounds; secondary.frame = bounds
            layer.anchorPoint = corner
            primary.textColor = .label; secondary.textColor = .secondaryLabel
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        func setActive(_ active: Bool) {
            let scale: CGFloat = active ? 1 : 10 / 15
            transform = CGAffineTransform(scaleX: scale, y: scale)
            primary.alpha = active ? 1 : 0; secondary.alpha = active ? 0 : 1
        }
    }

    func setTranslationHighlight(_ highlighted: Bool) {
        for glyph in [chinese, english] {
            glyph.primary.textColor = highlighted ? .white : .label
            glyph.secondary.textColor = highlighted ? UIColor.white.withAlphaComponent(0.75) : .secondaryLabel
        }
    }
}
