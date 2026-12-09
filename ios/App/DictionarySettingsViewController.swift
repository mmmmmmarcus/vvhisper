import UIKit

/// Edits recognition hints in the same local profile used by dictation and sync.
final class DictionarySettingsViewController: UITableViewController {
    private var words: [String] = []
    init() { super.init(style: .insetGrouped); title = "Dictionary" }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.editWord(nil) })
    }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); reload() }
    private func reload() {
        words = Self.words(in: PrivateCredentials.document())
        tableView.reloadData()
    }
    private static func words(in document: PortableConfiguration?) -> [String] {
        guard case .array(let values) = document?.profile?["dictionary"] else { return [] }
        return values.compactMap { if case .string(let word) = $0 { return word }; return nil }
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { words.count }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "Add words and names to help voice recognition."
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration(); content.text = words[path.row]
        content.textProperties.numberOfLines = 0; cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true); editWord(path.row)
    }
    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt path: IndexPath) {
        guard editingStyle == .delete else { return }
        var updated = words; updated.remove(at: path.row); save(updated)
    }
    private func editWord(_ index: Int?) {
        let alert = UIAlertController(title: index == nil ? "Add Word" : "Edit Word", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = index.map { self.words[$0] }; field.placeholder = "Word or name"
            field.autocorrectionType = .no; field.autocapitalizationType = .none
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak alert] _ in
            guard let self, let word = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !word.isEmpty else { return }
            var updated = self.words
            if let index { updated[index] = word } else { updated.append(word) }
            self.save(updated)
        })
        present(alert, animated: true)
    }
    private func save(_ updated: [String]) {
        do {
            var document = PrivateCredentials.document() ?? PortableConfiguration(settings: .init())
            // A profile refresh while editing must not silently replace newer dictionary values.
            guard Self.words(in: document) == words else { throw ConfigurationError.conflict }
            var profile = document.profile ?? [:]
            profile["dictionary"] = .array(updated.map(ProfileValue.string)); document.profile = profile
            try PrivateCredentials.save(document)
            reload()
        } catch {
            reload()
            let alert = UIAlertController(title: "Couldn’t Save Dictionary", message: "The profile may have changed, or the word could not be saved. Please try again.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default)); present(alert, animated: true)
        }
    }
}
