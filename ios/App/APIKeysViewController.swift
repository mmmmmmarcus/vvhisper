import UIKit

/// Edits the same credentials used by profile import, export and iCloud sync.
@MainActor final class APIKeysViewController: UITableViewController {
    private let load: () throws -> PortableConfiguration.Credentials
    private let save: (PortableConfiguration.Credentials) throws -> Void
    private var baseline: PortableConfiguration.Credentials?
    private var fields: [UITextField] = []
    init(load: @escaping () throws -> PortableConfiguration.Credentials = {
        try MobileConfiguration.sync.document(includeKeys: true).credentials ?? .init()
    }, save: @escaping (PortableConfiguration.Credentials) throws -> Void = { keys in
        try MobileConfiguration.sync.apply(.init(settings: .init(), credentials: keys))
        MobileConfiguration.sync.refresh()
    }) {
        self.load = load; self.save = save
        super.init(style: .insetGrouped)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad(); title = "API Keys"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Save", style: .done, target: self, action: #selector(saveKeys))
        do { baseline = try load() } catch {
            navigationItem.rightBarButtonItem?.isEnabled = false
        }
        for (index, value) in [baseline?.seedASR, baseline?.polishing].enumerated() {
            let field = UITextField()
            field.text = value; field.placeholder = "Enter API key"
            field.isSecureTextEntry = true; field.autocorrectionType = .no; field.autocapitalizationType = .none
            field.spellCheckingType = .no; field.smartQuotesType = .no; field.smartDashesType = .no
            field.accessibilityIdentifier = index == 0 ? "keys.seed" : "keys.ark"
            field.accessibilityLabel = index == 0 ? "Seed ASR API Key" : "Volcengine Ark API Key"
            let show = UIButton(type: .system); show.setTitle("Show", for: .normal)
            show.addAction(UIAction { [weak field, weak show] _ in
                guard let field else { return }; field.isSecureTextEntry.toggle()
                show?.setTitle(field.isSecureTextEntry ? "Show" : "Hide", for: .normal)
            }, for: .touchUpInside)
            show.sizeToFit(); field.rightView = show; field.rightViewMode = .always
            fields.append(field)
        }
    }
    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 1 }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Seed ASR — Dictation" : "Volcengine Ark — Polishing"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if baseline == nil { return "Couldn’t read the local profile. Reopen this page to try again." }
        return section == 1 ? "Keys are saved on this device and included in your JSON profile. A linked iCloud profile syncs them. You can enter either key to get started." : nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(); cell.selectionStyle = .none
        let field = fields[path.section]; field.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
            field.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
            field.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 28)])
        return cell
    }
    @objc func saveKeys() {
        guard let baseline else { return }
        do {
            let current = try load()
            guard current.seedASR == baseline.seedASR, current.polishing == baseline.polishing else {
                notice("The profile changed while you were editing. Reopen this page to load its latest keys."); return
            }
            let seed = fields[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let ark = fields[1].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !(seed.isEmpty && baseline.seedASR != nil), !(ark.isEmpty && baseline.polishing != nil) else {
                notice("Enter a replacement for the saved key, or go back to keep it."); return
            }
            let keys = PortableConfiguration.Credentials(seedASR: seed.isEmpty ? nil : seed, polishing: ark.isEmpty ? nil : ark)
            _ = try PortableConfiguration(settings: .init(), credentials: keys).encoded()
            try save(keys); self.baseline = try load()
            notice("API keys saved.")
        } catch { notice("Couldn’t save API keys. Check for spaces inside each key and try again.") }
    }
    private func notice(_ message: String) {
        let alert = UIAlertController(title: "API Keys", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default)); present(alert, animated: true)
    }
}
