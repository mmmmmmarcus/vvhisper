import UIKit

/// Standard grouped settings keep status, setup and preferences separate from typing.
final class MainSettingsViewController: SettingsTableViewController {
    private var preferences: KeyboardPreferences
    private let loadPreferences: () -> KeyboardPreferences
    private let savePreferences: (KeyboardPreferences) throws -> Void
    private let sentencePunctuationSwitch = UISwitch()
    private let outputDefaults: UserDefaults
    private lazy var hapticCell = HapticParameterCell(title: "Strength", identifier: SettingsRow.strength.rawValue, allowsOff: true)
    private lazy var sharpnessCell = HapticParameterCell(title: "Sharpness", identifier: SettingsRow.sharpness.rawValue, allowsOff: false)
    private lazy var feedback = KeyboardHaptics()
    private var lastHapticPreview: TimeInterval = 0
    private let timings: DictationTimingStore

    init(page: SettingsPage = .home, loadPreferences: @escaping () -> KeyboardPreferences = { .load() },
         savePreferences: @escaping (KeyboardPreferences) throws -> Void = { try $0.save() },
         outputDefaults: UserDefaults = VoiceConfiguration.defaults,
         timings: DictationTimingStore = .shared) {
        self.loadPreferences = loadPreferences; self.savePreferences = savePreferences
        self.timings = timings
        self.outputDefaults = outputDefaults
        preferences = loadPreferences()
        super.init(page: page)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        if page == .haptics {
            hapticCell.onPrepare = { [weak self] in self?.feedback.prepare() }
            hapticCell.onChange = { [weak self] strength in self?.setHaptics(strength: strength) }
            sharpnessCell.onPrepare = { [weak self] in self?.feedback.prepare() }
            sharpnessCell.onChange = { [weak self] sharpness in self?.setHaptics(sharpness: sharpness) }
            updateHaptics()
        }
        guard page == .dictation else { return }
        sentencePunctuationSwitch.isOn = DictationOutputSettings.load(outputDefaults).sentencePunctuation
        sentencePunctuationSwitch.accessibilityLabel = "Short-Sentence End Punctuation"
        sentencePunctuationSwitch.accessibilityIdentifier = "dictation.sentence-punctuation"
        sentencePunctuationSwitch.addTarget(self, action: #selector(setSentencePunctuation), for: .valueChanged)
    }

    private func updateHaptics() {
        hapticCell.update(preferences.hapticStrength); sharpnessCell.update(preferences.hapticSharpness)
        feedback.configure(preferences)
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if page == .haptics { preferences = loadPreferences(); updateHaptics(); feedback.prepare() }
        if page == .dictation {
            sentencePunctuationSwitch.isOn = DictationOutputSettings.load(outputDefaults).sentencePunctuation
        }
        if page == .home || page == .dictation {
            VoiceHost.shared.onChange = { [weak self] in self?.refreshVoiceStatus() }
        }
        tableView.reloadData()
    }
    override func viewWillDisappear(_ animated: Bool) {
        if page == .haptics { feedback.stop() }
        super.viewWillDisappear(animated)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = row(at: indexPath)
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            ? UIListContentConfiguration.subtitleCell() : UIListContentConfiguration.valueCell()
        content.imageProperties.maximumSize = CGSize(width: 22, height: 22)
        content.imageProperties.tintColor = .systemBlue
        cell.accessoryType = .disclosureIndicator
        switch row {
        case .dictation:
            content.text = SettingsPage.dictation.rawValue
            let host = VoiceHost.shared
            content.secondaryText = host.enabled ? "Ready" : host.enabling || host.status == "Preparing voice input." ? "Preparing…" : "Unavailable"
            content.image = UIImage(systemName: "waveform")
        case .setup:
            content.text = SettingsPage.setup.rawValue; content.image = UIImage(systemName: "keyboard")
        case .diagnostics:
            content.text = SettingsPage.diagnostics.rawValue; content.image = UIImage(systemName: "stethoscope")
        case .haptics:
            content.text = SettingsPage.haptics.rawValue; content.image = UIImage(systemName: "hand.tap")
        case .voiceStatus:
            content = .subtitleCell()
            content.text = "Status"
            content.secondaryText = VoiceHost.shared.enabled ? "Ready to dictate" : VoiceHost.shared.enabling ? "Getting ready…" : VoiceHost.shared.status
            content.secondaryTextProperties.numberOfLines = 0
            content.secondaryTextProperties.color = .secondaryLabel
            content.image = UIImage(systemName: VoiceHost.shared.enabled ? "waveform.circle.fill" : "waveform.circle")
            content.imageProperties.tintColor = .systemBlue
            content.imageProperties.maximumSize = CGSize(width: 22, height: 22)
            cell.accessoryType = .none
            cell.selectionStyle = .none
        case .polishing:
            content.text = "Polish Dictation"
            content.secondaryText = DictationPolishSettings.load().enabled ? "On" : "Off"
            content.image = UIImage(systemName: "text.badge.checkmark")
        case .sentencePunctuation:
            content = .subtitleCell()
            content.text = "Short-Sentence End Punctuation"
            content.secondaryTextProperties.numberOfLines = 0
            cell.accessoryType = .none; cell.accessoryView = sentencePunctuationSwitch
            cell.selectionStyle = .none
        case .syncTransfer:
            content.text = "Sync and Transfer"
            content.image = UIImage(systemName: "arrow.triangle.2.circlepath")
        case .tryKeyboard:
            content.text = "Try Keyboard"
            content.image = UIImage(systemName: "character.cursor.ibeam")
        case .typingAssistance:
            content.text = SettingsPage.typing.rawValue
            content.image = UIImage(systemName: "textformat.abc")
        case .snippets:
            content.text = "Snippets"
            content.image = UIImage(systemName: "text.bubble")
        case .keyboardDimensions:
            content.text = KeyboardDimensionCopy.title
            content.image = UIImage(systemName: "ruler")
        case .testTap:
            content.text = "Test Tap"; content.image = UIImage(systemName: "hand.tap")
            content.textProperties.color = .systemBlue; cell.accessoryType = .none
        case .timingSummary:
            content = .subtitleCell()
            content.text = "Release to Text"
            content.secondaryText = DictationTimingSummary(timings.load()).text
            content.secondaryTextProperties.numberOfLines = 0
            content.secondaryTextProperties.color = .secondaryLabel
            content.image = UIImage(systemName: "stopwatch")
            cell.accessoryType = .none; cell.selectionStyle = .none
        case .copyTiming:
            content.text = "Copy Timing JSON"; content.image = UIImage(systemName: "doc.on.doc")
            content.textProperties.color = .systemBlue; cell.accessoryType = .none
        case .englishSuggestions, .smartSpacing, .mixedTyping:
            preconditionFailure("Typing rows belong to TypingSettingsViewController")
        case .strength: return hapticCell
        case .sharpness: return sharpnessCell
        case .keyboardSettings:
            content.text = "Open System Settings"
            content.image = UIImage(systemName: "keyboard")
        }
        cell.accessibilityIdentifier = row.rawValue
        content.textProperties.numberOfLines = 0; content.secondaryTextProperties.numberOfLines = 0
        content.imageProperties.reservedLayoutSize = CGSize(width: 22, height: 22)
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch row(at: indexPath) {
        case .dictation: push(.dictation)
        case .haptics: push(.haptics)
        case .diagnostics: push(.diagnostics)
        case .setup: push(.setup)
        case .syncTransfer: navigationController?.pushViewController(ConfigurationTransferViewController(style: .insetGrouped), animated: true)
        case .polishing: navigationController?.pushViewController(PolishSettingsViewController(), animated: true)
        case .tryKeyboard: navigationController?.pushViewController(KeyboardTestViewController(), animated: true)
        case .keyboardSettings: UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
        case .typingAssistance: navigationController?.pushViewController(TypingSettingsViewController(load: loadPreferences, save: savePreferences), animated: true)
        case .snippets: navigationController?.pushViewController(SnippetListViewController(), animated: true)
        case .keyboardDimensions: navigationController?.pushViewController(KeyboardDimensionsViewController(), animated: true)
        case .testTap: feedback.tap()
        case .copyTiming:
            UIPasteboard.general.string = timings.exportJSON()
            let alert = UIAlertController(title: "Timing Copied", message: "Durations and outcomes only, without dictated text or keys.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
        case .voiceStatus, .sentencePunctuation, .strength, .sharpness, .mixedTyping, .englishSuggestions, .smartSpacing, .timingSummary: break
        }
    }

    private func push(_ page: SettingsPage) {
        let destination = MainSettingsViewController(page: page, loadPreferences: loadPreferences,
            savePreferences: savePreferences, outputDefaults: outputDefaults, timings: timings)
        navigationController?.pushViewController(destination, animated: true)
    }
    private func refreshVoiceStatus() {
        guard isViewLoaded, let path = path(to: page == .home ? .dictation : .voiceStatus) else { return }
        tableView.reloadRows(at: [path], with: .none)
    }
    @objc private func setSentencePunctuation() {
        DictationOutputSettings(sentencePunctuation: sentencePunctuationSwitch.isOn).save(outputDefaults)
    }
    @discardableResult func setHaptics(strength: Double? = nil, sharpness: Double? = nil) -> Bool {
        // Other pages/processes can change independent settings while this page is open.
        let current = loadPreferences()
        var updated = current
        if let strength { updated.hapticStrength = KeyboardPreferences.normalizedStrength(strength) }
        if let sharpness { updated.hapticSharpness = KeyboardPreferences.normalizedSharpness(sharpness) }
        // A locked store may read as defaults. For a visible adjustment, attempt
        // the write even if the requested value happens to match that fallback.
        let changedOnScreen = (strength != nil && updated.hapticStrength != preferences.hapticStrength)
            || (sharpness != nil && updated.hapticSharpness != preferences.hapticSharpness)
        guard changedOnScreen || updated != current else {
            preferences = current; updateHaptics(); return true
        }
        do { try savePreferences(updated) }
        catch {
            updateHaptics() // Restore both controls from the last displayed, confirmed values.
            let alert = UIAlertController(title: "Couldn’t Save Setting", message: "Please try again.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return false
        }
        preferences = updated; updateHaptics()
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
