import UIKit
#if KEYBOARD_TESTING
@testable import vvhisper
#endif

/// Hit target only in a vacant header on any palette. No recognizer on keys or candidates.
final class EmptyCandidateStripe: UIView {
    var onPull: ((CGFloat, Bool, Bool) -> Void)? // distance, finished, commit
    var onReveal: (() -> Bool)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.label.withAlphaComponent(0.001)
        isAccessibilityElement = true; accessibilityTraits = .button
        accessibilityIdentifier = "keyboard.empty-candidate-stripe"; accessibilityLabel = "Show shortcuts"
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pulled(_:)))
        pan.maximumNumberOfTouches = 1; addGestureRecognizer(pan)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func accessibilityActivate() -> Bool { onReveal?() ?? false }
    static func qualifies(_ distance: CGFloat, _ vertical: CGFloat) -> Bool {
        distance >= 24 && distance > abs(vertical) * 1.5
    }
    @objc private func pulled(_ pan: UIPanGestureRecognizer) {
        let delta = pan.translation(in: self), left = -delta.x
        let ended = pan.state != .began && pan.state != .changed
        onPull?(left > abs(delta.y) * 1.5 ? left : 0, ended, pan.state == .ended && Self.qualifies(left, delta.y))
    }
}

/// Recent clipboard content, revealed by an empty-header pull.
final class ClipPillStrip: UIView, UIGestureRecognizerDelegate {
    static let stripHeight: CGFloat = 44
    static let pillHeight = KeyboardPillStyle.height
    static let leadingInset: CGFloat = 8
    static let spacing: CGFloat = 6
    static let trailingFadeWidth: CGFloat = 24

    let scroll = ClipPillScrollView()
    private(set) var clips: [ClipPill] = []
    private(set) var clipButtons: [ClipPillButton] = []
    private let trailingFade = CAGradientLayer()
    var onSelect: ((ClipPill) -> Void)?

    var onDismiss: (() -> Void)?
    var dismissible = false {
        didSet {
            guard dismissible != oldValue else { return }
            dismissPan.isEnabled = dismissible
            updateDismissAccessibility()
        }
    }
    private lazy var dismissPan: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(draggedRight(_:)))
        pan.delegate = self; pan.maximumNumberOfTouches = 1; pan.isEnabled = false
        return pan
    }()
    // Latch eligibility at touch-down, before scrolling changes the offset. Use
    // a separate simultaneous pan: UIScrollView can reset its own translation
    // or decline tracking altogether for a row that fits the viewport.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        dismissible && scroll.contentOffset.x <= 0.5
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dismissPan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        let velocity = dismissPan.velocity(in: self)
        return velocity.x > abs(velocity.y) * 1.5
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other === scroll.panGestureRecognizer
    }
    @objc private func draggedRight(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended, dismissible else { return }
        let delta = pan.translation(in: self)
        if EmptyCandidateStripe.qualifies(delta.x, delta.y) { onDismiss?() }
    }

    /// Every pill in visual order.
    var pills: [ClipPillButton] { clipButtons }
    var accessibilityFocusTarget: UIView { clipButtons.first.map { $0 as UIView } ?? self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // No visible fill (designer 2026-11-27), but keep an imperceptible paint so
        // the remote keyboard host still delivers touches in the gaps.
        backgroundColor = UIColor.label.withAlphaComponent(0.001)
        isOpaque = false
        accessibilityIdentifier = "keyboard.input-helpers"
        scroll.showsHorizontalScrollIndicator = false; scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.delaysContentTouches = false; scroll.canCancelContentTouches = true
        for effect in [scroll.topEdgeEffect, scroll.bottomEdgeEffect, scroll.leftEdgeEffect, scroll.rightEdgeEffect] { effect.isHidden = true }
        scroll.accessibilityIdentifier = "keyboard.clip-pills"
        trailingFade.startPoint = CGPoint(x: 0, y: 0.5)
        trailingFade.endPoint = CGPoint(x: 1, y: 0.5)
        trailingFade.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        addGestureRecognizer(dismissPan)
        scroll.onLayout = { [weak self] in self?.updateTrailingFade() }
        // Pin the viewport during host self-sizing: a frame set in layoutSubviews
        // arrives too late for keyboard height negotiation after a resize.
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        accessibilityLabel = "Clipboard shortcuts"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Rebuilds only when the clips change, so taps never reorder or flicker pills.
    func show(_ newClips: [ClipPill]) {
        guard newClips != clips else { return }
        clips = newClips
        clipButtons.forEach { $0.removeFromSuperview() }
        clipButtons = newClips.enumerated().map { index, clip in
            let button = ClipPillButton(clip: clip)
            button.accessibilityIdentifier = clip.isCode ? "keyboard.paste-code" : "keyboard.clip.\(index - (newClips.first?.isCode == true ? 1 : 0))"
            button.addAction(UIAction { [weak self] _ in self?.onSelect?(clip) }, for: .touchUpInside)
            scroll.addSubview(button)
            return button
        }
        updateDismissAccessibility()
        setNeedsLayout()
    }

    private func updateDismissAccessibility() {
        let actions = dismissible ? [UIAccessibilityCustomAction(name: "Hide shortcuts") { [weak self] _ in
            self?.onDismiss?(); return true
        }] : nil
        isAccessibilityElement = dismissible && clipButtons.isEmpty
        accessibilityCustomActions = actions
        for (index, pill) in clipButtons.enumerated() { pill.accessibilityCustomActions = index == 0 ? actions : nil }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var x = Self.leadingInset
        for pill in pills {
            let width = pill.intrinsicContentSize.width
            pill.frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
            x += width + Self.spacing
        }
        scroll.contentSize = CGSize(width: x - Self.spacing + Self.leadingInset, height: bounds.height)
        updateTrailingFade()
    }

    /// Same alpha-only technique as CandidatePanel: pills fade to transparent over
    /// the system glass while the row continues past the trailing edge.
    private func updateTrailingFade() {
        let bounds = scroll.bounds
        let fade = Self.trailingFadeWidth
        let overflows = scroll.contentSize.width - bounds.maxX > 0.5
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard overflows, bounds.width > fade else {
            if scroll.layer.mask != nil { scroll.layer.mask = nil }
            return
        }
        trailingFade.frame = bounds
        trailingFade.locations = [0, NSNumber(value: Double((bounds.width - fade) / bounds.width)), 1]
        if scroll.layer.mask !== trailingFade { scroll.layer.mask = trailingFade }
    }
}

final class ClipPillScrollView: UIScrollView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() { super.layoutSubviews(); onLayout?() }
    // Scrolling from a pill cancels its tap (UIScrollView keeps UIControl touches by default).
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}

/// Shared visual styling for clipboard and snippet pills.
enum KeyboardPillStyle {
    static let height: CGFloat = 32
    static let font = UIFont.systemFont(ofSize: 15, weight: .regular)
    static let leadingPadding: CGFloat = 11, trailingPadding: CGFloat = 14
    static let restingFill = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.14) : UIColor(white: 0, alpha: 0.07) }
    static let pressedFill = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.26) : UIColor(white: 0, alpha: 0.15) }
    static func configure(_ capsule: UIView) {
        capsule.layer.cornerRadius = height / 2; capsule.layer.cornerCurve = .circular
        capsule.clipsToBounds = true; update(capsule, highlighted: false)
    }
    static func update(_ capsule: UIView, highlighted: Bool) {
        capsule.backgroundColor = highlighted ? pressedFill : restingFill
        (capsule as? KeyboardPillCapsule)?.applySkin(highlighted: highlighted)
    }
    static func frame(in bounds: CGRect) -> CGRect {
        // Lift only the visible capsule, keeping the full row available for taps.
        CGRect(x: 0, y: max(0, ((bounds.height - height) / 2).rounded() - 2), width: bounds.width, height: height)
    }
    static func textFrame(in bounds: CGRect, leading: CGFloat = leadingPadding) -> CGRect {
        let line = ceil(font.lineHeight)
        return CGRect(x: leading, y: bounds.midY - line / 2, width: max(0, bounds.width - leading - trailingPadding), height: line)
    }
}

/// Reuses the key surface paint without changing a pill's size or tap target.
final class KeyboardPillCapsule: UIView {
    private let gloss = KeyboardSkinGloss()
    private var highlighted = false
    override init(frame: CGRect) {
        super.init(frame: frame); layer.insertSublayer(gloss, at: 0)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (capsule: KeyboardPillCapsule, _: UITraitCollection) in
            capsule.applySkin(highlighted: capsule.highlighted)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func applySkin(highlighted: Bool) {
        self.highlighted = highlighted
        let skin = KeyboardSkinPaint.selected
        let authored = skin.palette(traitCollection)?.finish != nil
        clipsToBounds = !authored
        backgroundColor = highlighted ? KeyboardPillStyle.pressedFill : authored ? .clear : KeyboardPillStyle.restingFill
        gloss.configure(skin: skin, traits: traitCollection, role: \.function, bounds: bounds,
                        radius: min(bounds.width, bounds.height) / 2, suppressed: !authored || highlighted)
    }
    override func layoutSubviews() { super.layoutSubviews(); applySkin(highlighted: highlighted) }
    func refreshSkin() { applySkin(highlighted: highlighted) }
}

/// A shared capsule inside a full-height tap target.
final class ClipPillButton: UIButton {
    let capsule = KeyboardPillCapsule()
    let iconView = UIImageView()
    let titleView = UILabel()
    private(set) var clip: ClipPill?
    static let iconGap: CGFloat = 5
    static let clipIconConfiguration = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)

    init(clip: ClipPill) {
        self.clip = clip
        super.init(frame: .zero)
        for part in [capsule, iconView, titleView] as [UIView] { part.isUserInteractionEnabled = false; addSubview(part) }
        KeyboardPillStyle.configure(capsule)
        iconView.contentMode = .center; iconView.tintColor = .secondaryLabel
        iconView.image = UIImage(systemName: clip.kind.symbol, withConfiguration: Self.clipIconConfiguration)
        titleView.font = KeyboardPillStyle.font; titleView.textColor = .label
        titleView.numberOfLines = 1; titleView.lineBreakMode = .byClipping; titleView.text = clip.title
        accessibilityLabel = clip.accessibilityLabel; accessibilityTraits = .button
        isExclusiveTouch = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var intrinsicContentSize: CGSize {
        let icon = iconView.image?.size.width ?? 0
        let text = ceil((titleView.text as NSString? ?? "").size(withAttributes: [.font: KeyboardPillStyle.font]).width)
        return CGSize(width: KeyboardPillStyle.leadingPadding + icon + Self.iconGap + text + KeyboardPillStyle.trailingPadding, height: ClipPillStrip.stripHeight)
    }
    override var isHighlighted: Bool { didSet { KeyboardPillStyle.update(capsule, highlighted: isHighlighted) } }
    override func layoutSubviews() {
        super.layoutSubviews()
        capsule.frame = KeyboardPillStyle.frame(in: bounds)
        let icon = iconView.image?.size ?? .zero
        iconView.frame = CGRect(x: KeyboardPillStyle.leadingPadding, y: capsule.frame.midY - icon.height / 2, width: icon.width, height: icon.height)
        titleView.frame = KeyboardPillStyle.textFrame(in: capsule.frame, leading: iconView.frame.maxX + Self.iconGap)
    }
}
