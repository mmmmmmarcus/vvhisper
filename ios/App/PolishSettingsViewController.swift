import UIKit

private final class ModeSlider: UISlider {
    override func accessibilityIncrement() { step(1) }
    override func accessibilityDecrement() { step(-1) }
    private func step(_ delta: Float) {
        value = value.rounded() + delta
        sendActions(for: .valueChanged)
    }
}

final class PolishSettingsViewController: UITableViewController {
    private static var chinese: Bool { Locale.preferredLanguages.first?.hasPrefix("zh") == true }
    static var heading: String { chinese ? "听写模式" : "Dictation Mode" }
    private var currentMode: DictationMode?
    private let slider = ModeSlider()
    private let detail = UILabel()
    private let labels = UIStackView()
    private let cell = UITableViewCell()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = VoiceConfiguration.defaults) {
        self.defaults = defaults
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = Self.heading
        navigationItem.largeTitleDisplayMode = .never
        slider.maximumValue = 2
        slider.accessibilityIdentifier = "dictation.mode"
        slider.accessibilityLabel = title
        slider.addTarget(self, action: #selector(changed), for: .valueChanged)
        labels.distribution = .fillEqually
        for mode in DictationMode.allCases {
            let button = UIButton(type: .system)
            button.tag = mode.rawValue
            button.setTitle(mode.title, for: .normal)
            button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
            button.titleLabel?.adjustsFontForContentSizeCategory = true
            button.titleLabel?.numberOfLines = 0
            button.titleLabel?.textAlignment = .center
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            button.addTarget(self, action: #selector(tapped), for: .touchUpInside)
            labels.addArrangedSubview(button)
        }
        detail.numberOfLines = 0
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.adjustsFontForContentSizeCategory = true
        detail.textColor = .secondaryLabel
        cell.selectionStyle = .none
        cell.isAccessibilityElement = false
        // Align the three thumb positions with the centers of the tappable labels.
        let track = UIView()
        slider.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(slider)
        let content = UIStackView(arrangedSubviews: [track, labels, detail])
        content.axis = .vertical
        content.setCustomSpacing(8, after: labels)
        content.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(content)
        let margins = cell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            slider.leadingAnchor.constraint(equalTo: labels.arrangedSubviews[0].centerXAnchor, constant: -15),
            slider.trailingAnchor.constraint(equalTo: labels.arrangedSubviews[2].centerXAnchor, constant: 15),
            slider.topAnchor.constraint(equalTo: track.topAnchor),
            slider.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            slider.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            content.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            content.topAnchor.constraint(equalTo: margins.topAnchor, constant: 8),
            content.bottomAnchor.constraint(equalTo: margins.bottomAnchor, constant: -8)
        ])
        display(DictationPolishSettings.load(defaults).mode)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 1 }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell { cell }

    @objc private func tapped(_ sender: UIButton) {
        slider.value = Float(sender.tag)
        changed()
    }
    @objc private func changed() {
        guard let mode = DictationMode(rawValue: Int(slider.value.rounded())) else { return }
        slider.value = Float(mode.rawValue)
        guard currentMode != mode else { return }
        DictationPolishSettings(enabled: mode == .polished, fastest: mode == .fastest).save(defaults)
        display(mode)
        UIView.performWithoutAnimation { tableView.performBatchUpdates(nil) }
    }
    private func display(_ mode: DictationMode) {
        slider.value = Float(mode.rawValue)
        currentMode = mode
        slider.accessibilityValue = mode.title
        for button in labels.arrangedSubviews {
            let selected = button.tag == mode.rawValue
            button.tintColor = selected ? .systemBlue : .secondaryLabel
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        switch mode {
        case .fastest:
            detail.text = Self.chinese ? "边说边出字，松手后直接使用识别结果。"
                : "See words as you speak. Use the live result when you release."
        case .balanced:
            detail.text = Self.chinese ? "边说边出字，停顿时再次识别，修正听错的词。"
                : "See words as you speak. A second pass checks the audio at pauses."
        case .polished:
            detail.text = Self.chinese ? "二遍识别后，用 Seed 2.0 Mini 润色并应用词典。需要多等一会儿，未设词典时短句会跳过润色。"
                : "After a second pass, Seed 2.0 Mini improves phrasing and applies your dictionary. This takes longer. Short phrases skip polishing unless you have dictionary entries."
        }
    }
}
