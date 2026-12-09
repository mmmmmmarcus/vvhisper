import UIKit
#if KEYBOARD_TESTING
@testable import vvhisper
#endif

/// Flat, clipped carousel painted inside the unchanged language-key hit target.
final class LanguageKeyLegend: UIView {
    static let duration: TimeInterval = 0.12
    static let fontSize: CGFloat = 14
    static let labelDistance = fontSize * 1.65
    private let chinese = UILabel()
    private let english = UILabel()
    private var layoutSize: CGSize = .zero
    private(set) var language: KeyboardLanguage?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        clipsToBounds = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        for (label, text) in [(chinese, "中"), (english, "EN")] {
            label.text = text
            label.font = .systemFont(ofSize: Self.fontSize, weight: .medium)
            label.textAlignment = .center; label.textColor = KeyboardSkinPaint.text
            addSubview(label)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard layoutSize != bounds.size else { return }
        layoutSize = bounds.size
        // Rotation/resizing ends only the decorative animation, never a touch.
        for label in [chinese, english] {
            label.layer.removeAllAnimations()
            label.bounds.size = label.intrinsicContentSize
            label.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        UIView.performWithoutAnimation { self.applyLanguage() }
    }

    func setLanguage(_ newValue: KeyboardLanguage, animated: Bool,
                     reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled) {
        guard newValue != language else { return }
        let initialized = language != nil
        layoutIfNeeded()
        language = newValue
        if animated && initialized && !reduceMotion {
            UIView.animate(withDuration: Self.duration, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                self.applyLanguage()
            }
        } else {
            for label in [chinese, english] { label.layer.removeAllAnimations() }
            UIView.performWithoutAnimation { self.applyLanguage() }
        }
    }

    func applySkin() {
        chinese.textColor = KeyboardSkinPaint.text; english.textColor = KeyboardSkinPaint.text
    }

    private func applyLanguage() {
        let chineseSelected = language != .english
        chinese.transform = CGAffineTransform(translationX: chineseSelected ? 0 : Self.labelDistance, y: 0)
        english.transform = CGAffineTransform(translationX: chineseSelected ? -Self.labelDistance : 0, y: 0)
        chinese.alpha = chineseSelected ? 1 : 0.45
        english.alpha = chineseSelected ? 0.45 : 1
    }

}
