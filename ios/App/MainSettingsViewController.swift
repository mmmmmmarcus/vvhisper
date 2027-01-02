import SwiftUI
import UIKit

final class MainSettingsViewController: UITableViewController {
    private let loadPreferences: () -> KeyboardPreferences
    private let savePreferences: (KeyboardPreferences) throws -> Void
    private let outputDefaults: UserDefaults
    private let sentencePunctuationSwitch = UISwitch()

    init(loadPreferences: @escaping () -> KeyboardPreferences = { .load() },
         savePreferences: @escaping (KeyboardPreferences) throws -> Void = { try $0.save() },
         outputDefaults: UserDefaults = VoiceConfiguration.defaults) {
        self.loadPreferences = loadPreferences; self.savePreferences = savePreferences
        self.outputDefaults = outputDefaults
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "vvhisper"
        NotificationCenter.default.addObserver(self, selector: #selector(refreshPlan), name: ProSubscription.changed, object: nil)
        if ServiceSession.baseURL != nil {
            VoiceHost.shared.onChange = { [weak self] in
                self?.tableView.reloadRows(at: [IndexPath(row: 3, section: 0)], with: .none)
            }
        }
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.backButtonDisplayMode = .minimal
        tableView.accessibilityIdentifier = "settings"
        tableView.rowHeight = UITableView.automaticDimension; tableView.estimatedRowHeight = 60
        sentencePunctuationSwitch.accessibilityLabel = "Sentence Punctuation"
        sentencePunctuationSwitch.accessibilityIdentifier = "dictation.sentence-punctuation"
        sentencePunctuationSwitch.addTarget(self, action: #selector(setSentencePunctuation), for: .valueChanged)
        sentencePunctuationSwitch.isOn = DictationOutputSettings.load(outputDefaults).sentencePunctuation
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sentencePunctuationSwitch.isOn = DictationOutputSettings.load(outputDefaults).sentencePunctuation
        tableView.reloadData()
    }
    private let rows: [[(String, String, String)]] = [
        [(PolishSettingsViewController.heading, "slider.horizontal.3", "polishing"),
         ("Sentence Punctuation", "textformat", "sentence-punctuation"),
         ("Dictionary", "character.book.closed", "dictionary"),
         ("API Keys", "key", "api-keys"),
         ("vvhisper Pro", "waveform.circle.fill", "pro")],
        [("System Keyboard Settings", "keyboard", "keyboard-settings"),
         ("Typing Settings", "textformat.abc", "typing-assistance"),
         ("Snippet", "text.bubble", "snippets"),
         ("Haptics", "hand.tap", "haptics")],
        [("Keyboard Playground", "character.cursor.ibeam", "try-keyboard")],
        [("Sync", "icloud", "sync-transfer"), ("Diagnostics", "stethoscope", "diagnostics")]
    ]
    override func numberOfSections(in tableView: UITableView) -> Int { rows.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows[section].count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        ["Voice Input", "On-screen Keyboard", nil, nil][section]
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        if path.section == 0, path.row == 3, ServiceSession.baseURL != nil {
            let host = VoiceHost.shared
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.textLabel?.text = "Voice Access"
            cell.detailTextLabel?.text = VoiceConfiguration.cloudConsent ? host.status : "Tap to set up cloud dictation."
            cell.detailTextLabel?.numberOfLines = 0
            cell.imageView?.image = UIImage(systemName: host.enabled && VoiceConfiguration.cloudConsent ? "checkmark.circle" : "mic")
            cell.selectionStyle = host.enabling ? .none : .default
            cell.accessibilityIdentifier = "settings.voice-access"
            return cell
        }
        let (title, symbol, identifier) = rows[path.section][path.row]
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = UIListContentConfiguration.valueCell()
        content.text = title; content.image = UIImage(systemName: symbol)
        content.imageProperties.maximumSize = CGSize(width: 24, height: 24)
        content.imageProperties.tintColor = .systemBlue
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityIdentifier = "settings." + identifier
        if path.section == 0 && path.row == 4, let usage = try? WeeklyDictation().status() {
            content.secondaryText = usage.pro ? "Active" : "\(usage.used) / 500 words"
        }
        if path.section == 0 && path.row == 0 { content.secondaryText = DictationPolishSettings.load().mode.title }
        if path.section == 0 && path.row == 1 {
            cell.accessoryType = .none; cell.accessoryView = sentencePunctuationSwitch; cell.selectionStyle = .none
        }
        cell.contentConfiguration = content
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        let destination: UIViewController
        switch (path.section, path.row) {
        case (0, 0): destination = PolishSettingsViewController()
        case (0, 2): destination = DictionarySettingsViewController()
        case (0, 3) where ServiceSession.baseURL != nil:
            guard !VoiceHost.shared.enabling else { return }
            let consent = UIAlertController(title: "Cloud Dictation", message: "When you dictate, Volcengine Seed processes your audio. AI polishing and translation can send your transcript and dictionary to Volcengine Ark. The vvhisper service verifies Apple transactions and tracks usage across devices. You can type without sharing voice data.", preferredStyle: .alert)
            if VoiceConfiguration.cloudConsent {
                consent.addAction(UIAlertAction(title: "Turn Off Cloud Dictation", style: .destructive) { [weak self] _ in
                    VoiceConfiguration.cloudConsent = false
                    self?.tableView.reloadData()
                })
                consent.addAction(UIAlertAction(title: "Microphone Settings", style: .default) { _ in
                    UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
                })
            }
            if !VoiceConfiguration.cloudConsent || !VoiceHost.shared.enabled {
                consent.addAction(UIAlertAction(title: "Allow Cloud Dictation", style: .default) { _ in
                    VoiceConfiguration.cloudConsent = true
                    VoiceRefresh.shared.schedule()
                    VoiceHost.shared.enable()
                })
            }
            consent.addAction(UIAlertAction(title: "Privacy Policy", style: .default) { _ in
                UIApplication.shared.open(URL(string: "https://vvhisper-voice.nothingmirror.workers.dev/privacy")!)
            })
            consent.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            present(consent, animated: true)
            return
        case (0, 4):
            destination = UIHostingController(rootView: ProView())
            destination.title = "vvhisper Pro"
            destination.navigationItem.largeTitleDisplayMode = .never
        case (0, 3): destination = APIKeysViewController()
        case (1, 0): UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!); return
        case (1, 1): destination = TypingSettingsViewController(load: loadPreferences, save: savePreferences)
        case (1, 2): destination = SnippetListViewController()
        case (1, 3): destination = HapticsSettingsViewController(loadPreferences: loadPreferences, savePreferences: savePreferences)
        case (2, 0): destination = KeyboardTestViewController()
        case (3, 0): destination = FileProfileViewController(style: .insetGrouped)
        case (3, 1): destination = DiagnosticLogViewController()
        default: return
        }
        navigationController?.pushViewController(destination, animated: true)
    }
    @objc private func refreshPlan() {
        tableView.reloadRows(at: [IndexPath(row: 4, section: 0)], with: .none)
    }
    @objc private func setSentencePunctuation() {
        DictationOutputSettings(sentencePunctuation: sentencePunctuationSwitch.isOn).save(outputDefaults)
    }
}
