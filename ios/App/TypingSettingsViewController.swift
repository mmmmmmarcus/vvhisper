import UIKit

final class TypingSettingsViewController: SettingsTableViewController {
    private let load: () -> KeyboardPreferences
    private let save: (KeyboardPreferences) throws -> Void
    init(load: @escaping () -> KeyboardPreferences, save: @escaping (KeyboardPreferences) throws -> Void) {
        self.load = load; self.save = save
        super.init(page: .typing)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated); tableView.reloadData()
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = row(at: indexPath), cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        let title: String, detail: String?, key: WritableKeyPath<KeyboardPreferences, Bool>
        switch row {
        case .englishSuggestions:
            (title, detail, key) = ("English Word Suggestions", "Space keeps what you typed.", \.autoCorrectionEnabled)
        case .smartSpacing:
            (title, detail, key) = ("Smart Spacing", "Adds a space after English punctuation or a selected English suggestion.", \.smartSpacingEnabled)
        case .mixedTyping:
            (title, detail, key) = ("More English Suggestions", nil, \.mixedTypingEnabled)
            cell.accessibilityIdentifier = row.rawValue
        default: preconditionFailure("Not a typing preference")
        }
        let toggle = UISwitch(); toggle.isOn = load()[keyPath: key]
        toggle.accessibilityLabel = title
        toggle.accessibilityIdentifier = row == .mixedTyping ? "keyboard.mixed-typing" : row.rawValue
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self, let toggle else { return }
            var preferences = self.load()
            let previous = preferences[keyPath: key]; preferences[keyPath: key] = toggle.isOn
            do { try self.save(preferences) }
            catch {
                toggle.isOn = previous
                let alert = UIAlertController(title: "Couldn’t Save Setting", message: "Please try again.", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default)); self.present(alert, animated: true)
            }
        }, for: .valueChanged)
        var content = UIListContentConfiguration.subtitleCell(); content.text = title; content.secondaryText = detail
        content.textProperties.numberOfLines = 0; content.secondaryTextProperties.numberOfLines = 0
        content.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = content; cell.accessoryView = toggle; cell.selectionStyle = .none
        return cell
    }
}
