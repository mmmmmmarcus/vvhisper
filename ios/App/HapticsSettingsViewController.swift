import UIKit

final class HapticsSettingsViewController: UITableViewController {
    private var preferences: KeyboardPreferences
    private let loadPreferences: () -> KeyboardPreferences
    private let savePreferences: (KeyboardPreferences) throws -> Void
    private let hapticCell = HapticParameterCell(title: "Strength", identifier: "keyboard.haptic-strength", allowsOff: true)
    private let sharpnessCell = HapticParameterCell(title: "Sharpness", identifier: "keyboard.haptic-sharpness", allowsOff: false)
    private let feedback = KeyboardHaptics()
    private var lastHapticPreview: TimeInterval = 0

    init(loadPreferences: @escaping () -> KeyboardPreferences = { .load() },
         savePreferences: @escaping (KeyboardPreferences) throws -> Void = { try $0.save() }) {
        self.loadPreferences = loadPreferences; self.savePreferences = savePreferences
        preferences = loadPreferences()
        super.init(style: .insetGrouped)
        title = "Haptics"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 90
        hapticCell.onPrepare = { [weak self] in self?.feedback.prepare() }
        hapticCell.onChange = { [weak self] in self?.setHaptics(strength: $0) }
        sharpnessCell.onPrepare = { [weak self] in self?.feedback.prepare() }
        sharpnessCell.onChange = { [weak self] in self?.setHaptics(sharpness: $0) }
        refresh()
    }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); refresh() }
    private func refresh() {
        preferences = loadPreferences()
        hapticCell.update(preferences.hapticStrength); sharpnessCell.update(preferences.hapticSharpness)
        feedback.configure(preferences); feedback.prepare()
    }
    override func viewWillDisappear(_ animated: Bool) { feedback.stop(); super.viewWillDisappear(animated) }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 3 }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "Strength controls force. Sharpness changes the tap from soft to crisp. Use − and + for 1% adjustments. Set Strength to Off for no haptics."
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        if path.row < 2 { return path.row == 0 ? hapticCell : sharpnessCell }
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.text = "Test Tap"; content.image = UIImage(systemName: "hand.tap")
        content.textProperties.color = .systemBlue; cell.contentConfiguration = content
        cell.accessibilityIdentifier = "settings.test-haptic"
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        if path.row == 2 { feedback.tap() }
    }
    @discardableResult func setHaptics(strength: Double? = nil, sharpness: Double? = nil) -> Bool {
        let previous = preferences
        if let strength { preferences.hapticStrength = KeyboardPreferences.normalizedStrength(strength) }
        if let sharpness { preferences.hapticSharpness = KeyboardPreferences.normalizedSharpness(sharpness) }
        guard previous != preferences else { return true }
        do { try savePreferences(preferences) }
        catch {
            preferences = previous; hapticCell.update(previous.hapticStrength); sharpnessCell.update(previous.hapticSharpness)
            let alert = UIAlertController(title: "Couldn’t Save Setting", message: "Please try again.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return false
        }
        hapticCell.update(preferences.hapticStrength); sharpnessCell.update(preferences.hapticSharpness)
        feedback.configure(preferences)
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastHapticPreview >= 0.07 { feedback.tap(); lastHapticPreview = now }
        feedback.prepare()
        return true
    }

}

private final class HapticParameterCell: UITableViewCell {
    private let slider = UISlider()
    private let stepper = UIStepper()
    private let value = UILabel()
    private let allowsOff: Bool
    var onPrepare: (() -> Void)?
    var onChange: ((Double) -> Void)?

    init(title: String, identifier: String, allowsOff: Bool) {
        self.allowsOff = allowsOff
        super.init(style: .default, reuseIdentifier: nil)
        selectionStyle = .none
        let label = UILabel()
        label.text = title; label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        value.font = .preferredFont(forTextStyle: .body); value.adjustsFontForContentSizeCategory = true
        value.textColor = .secondaryLabel; value.textAlignment = .right
        value.setContentHuggingPriority(.required, for: .horizontal)
        let heading = UIStackView(arrangedSubviews: [label, value]); heading.axis = .horizontal; heading.spacing = 12
        slider.minimumValue = 0; slider.maximumValue = 1
        slider.accessibilityLabel = "Haptic \(title.lowercased())"
        slider.accessibilityIdentifier = identifier
        slider.addTarget(self, action: #selector(prepareFeedback), for: .touchDown)
        slider.addTarget(self, action: #selector(changed), for: .valueChanged)
        stepper.minimumValue = 0; stepper.maximumValue = 100; stepper.stepValue = 1
        stepper.accessibilityLabel = "Fine-adjust haptic \(title.lowercased())"
        stepper.accessibilityIdentifier = identifier + ".fine"
        stepper.addTarget(self, action: #selector(prepareFeedback), for: .touchDown)
        stepper.addTarget(self, action: #selector(stepped), for: .valueChanged)
        let controls = UIStackView(arrangedSubviews: [slider, stepper]); controls.spacing = 16; controls.alignment = .center
        let stack = UIStackView(arrangedSubviews: [heading, controls])
        stack.axis = .vertical; stack.spacing = 8; stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let guide = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor), stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 6), stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -6),
            slider.heightAnchor.constraint(greaterThanOrEqualToConstant: 36)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func update(_ strength: Double) {
        slider.value = Float(strength)
        stepper.value = (strength * 100).rounded()
        let text = strength == 0 && allowsOff ? "Off" : "\(Int((strength * 100).rounded()))%"
        value.text = text; slider.accessibilityValue = text; stepper.accessibilityValue = text
    }
    @objc private func prepareFeedback() { onPrepare?() }
    @objc private func changed() {
        let strength = KeyboardPreferences.normalizedStrength(Double(slider.value))
        update(strength); onChange?(strength)
    }
    @objc private func stepped() { let value = stepper.value / 100; update(value); onChange?(value) }
}
