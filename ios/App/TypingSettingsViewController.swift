import UIKit

final class TypingSettingsViewController: UITableViewController {
    private let load: () -> KeyboardPreferences
    private let save: (KeyboardPreferences) throws -> Void
    private let clearLearning: () throws -> Void
    private struct Toggle {
        let title: String, identifier: String
        let path: WritableKeyPath<KeyboardPreferences, Bool>
    }
    private let english = [
        Toggle(title: "English Word Suggestions", identifier: "typing.auto-correction", path: \.autoCorrectionEnabled),
        Toggle(title: "Smart Spacing", identifier: "typing.smart-spacing", path: \.smartSpacingEnabled),
        Toggle(title: "Auto-Correction", identifier: "typing.automatic-correction", path: \.automaticCorrectionEnabled),
    ]
    private let chinese = [
        Toggle(title: "Sentence Prediction", identifier: "typing.pinyin-grammar", path: \.pinyinGrammarEnabled),
        Toggle(title: "Learn My Words", identifier: "typing.pinyin-learning", path: \.pinyinLearningEnabled),
        Toggle(title: "Fuzzy Pinyin", identifier: "typing.fuzzy-pinyin", path: \.fuzzyPinyinEnabled),
    ]
    init(load: @escaping () -> KeyboardPreferences, save: @escaping (KeyboardPreferences) throws -> Void,
         clearLearning: @escaping () throws -> Void = { try KeyboardPreferences.requestLearningReset() }) {
        self.load = load; self.save = save; self.clearLearning = clearLearning
        super.init(style: .insetGrouped)
        title = "Typing Settings"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? english.count : chinese.count + 1
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "English" : "Chinese"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0
            ? "Auto-Correction fixes likely English typos on Space or punctuation. Backspace immediately restores the original word. Suggestions can also be selected manually. Smart Spacing adds a space after English punctuation and selected English candidates. Chinese Pinyin also tolerates mistyped letters when offering candidates. All typing assistance works on this device."
            : "Sentence Prediction ranks whole Chinese sentences with an on-device language model and the text you just typed; turn it off to compare with word-by-word ranking. Learn My Words remembers the Chinese words and names you choose and ranks them higher. With both options on, the keyboard suggests the next word after you choose the same pair twice. Words and pairs stay in the keyboard on this device and are never uploaded or backed up. Clearing them takes effect the next time the keyboard opens and needs Full Access. Fuzzy Pinyin treats z/zh, c/ch, s/sh, n/l, en/eng and in/ing as the same sound."
    }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        let toggles = indexPath.section == 0 ? english : chinese
        guard indexPath.row < toggles.count else {
            content.text = "Clear Learned Words"
            content.textProperties.color = .systemRed
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "typing.clear-learning"
            cell.accessibilityTraits = .button
            return cell
        }
        let item = toggles[indexPath.row], toggle = UISwitch()
        toggle.tag = indexPath.section * 100 + indexPath.row
        toggle.isOn = load()[keyPath: item.path]
        toggle.accessibilityLabel = item.title
        toggle.accessibilityIdentifier = item.identifier
        toggle.addTarget(self, action: #selector(changed(_:)), for: .valueChanged)
        content.text = item.title
        cell.contentConfiguration = content; cell.accessoryView = toggle; cell.selectionStyle = .none
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 1, indexPath.row == chinese.count else { return }
        let sheet = UIAlertController(title: "Clear Learned Words?", message: "The keyboard forgets every Chinese word and word pair it learned from your typing. This cannot be undone.", preferredStyle: .alert)
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.addAction(UIAlertAction(title: "Clear", style: .destructive) { [weak self] _ in
            guard let self else { return }
            do { try self.clearLearning() }
            catch { self.report("Couldn’t Clear Learned Words") }
        })
        present(sheet, animated: true)
    }
    @objc private func changed(_ sender: UISwitch) {
        var preferences = load()
        let item = (sender.tag >= 100 ? chinese : english)[sender.tag % 100]
        preferences[keyPath: item.path] = sender.isOn
        do { try save(preferences) }
        catch { tableView.reloadData(); report("Couldn’t Save Setting") }
    }
    private func report(_ title: String) {
        let alert = UIAlertController(title: title, message: "Please try again.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default)); present(alert, animated: true)
    }
}
