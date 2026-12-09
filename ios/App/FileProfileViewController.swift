import UIKit
import UniformTypeIdentifiers

final class FileProfileViewController: UITableViewController, UIDocumentPickerDelegate {
    private let sync = MobileConfiguration.sync
    private var exportURL: URL?
    private var exportPassword: String?
    private var linkExport = false
    private var linkImport = false
    private var working = false
    private var polling: Timer?
    private var exportDirectory: URL { FileManager.default.temporaryDirectory.appendingPathComponent("vvhisper-configuration-export", isDirectory: true) }
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Sync"
        try? FileManager.default.removeItem(at: exportDirectory)
        tableView.rowHeight = UITableView.automaticDimension; tableView.estimatedRowHeight = 60
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated); sync.refresh(); tableView.reloadData()
        polling = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tableView.reloadData() }
        }
    }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); polling?.invalidate(); polling = nil }
    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 + (sync.hasConflict ? 2 : 0) : 3
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Syncing States" : "Syncing Options"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 1 ? "Choose your JSON profile in iCloud Drive. It contains readable keys, dictionary, snippets and preferences; keep it private. Open vvhisper on each Apple device to receive file changes." : nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.text = path.section == 0
            ? [sync.status, "Keep This Device’s Values", "Keep File Values"][path.row]
            : ["Choose Profile", "Create New Profile", "Sync Now"][path.row]
        cell.isUserInteractionEnabled = !working && !sync.busy && !(path.section == 0 && path.row == 0)
        if path.section == 1 && path.row == 2 { cell.isUserInteractionEnabled = cell.isUserInteractionEnabled && sync.enabled }
        if path.section == 0 && path.row == 0 { cell.textLabel?.textColor = .secondaryLabel }
        if path.section == 1 && path.row < 2 { cell.accessoryType = .disclosureIndicator }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        switch (path.section, path.row) {
        case (0, 1): sync.refresh(resolution: .local)
        case (0, 2): sync.refresh(resolution: .file)
        case (1, 0): chooseFile(link: true)
        case (1, 1): exportFile(keys: true, link: true, password: "")
        case (1, 2): sync.refresh()
        default: break
        }
        tableView.reloadData()
    }
    private func chooseFile(link: Bool) {
        linkImport = link
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json], asCopy: false)
        picker.delegate = self; present(picker, animated: true)
    }
    private func exportFile(keys: Bool, link: Bool, password: String) {
        working = true; tableView.reloadData()
        Task {
            defer { working = false; tableView.reloadData() }
            do {
                clearExport()
                let document = try sync.document(includeKeys: keys)
                let data = try await Task.detached { try document.encoded() }.value
                let folder = exportDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let url = folder.appendingPathComponent("vvhisper-config.json"); exportURL = url
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                exportPassword = link ? password : nil; linkExport = link
                let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
                picker.delegate = self; present(picker, animated: true)
            } catch { clearExport(); notice(safeError(error)) }
        }
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        controller.dismiss(animated: true) { self.handlePicked(urls) }
    }
    private func handlePicked(_ urls: [URL]) {
        guard let url = urls.first else { clearExport(); return }
        if exportURL != nil {
            let password = exportPassword, link = linkExport
            clearExport()
            if link, let password {
                Task {
                    do { try await sync.connect(url, password: password); tableView.reloadData() }
                    catch { notice("Profile exported. Choose Profile to select the saved copy.") }
                }
            }
            return
        }
        let link = linkImport
        askPassword(creating: false) { password in
            self.working = true; self.tableView.reloadData()
            Task {
                defer { self.working = false; self.tableView.reloadData() }
                do {
                    if link { try await self.sync.connect(url, password: password) }
                    else {
                        let value = try await Task.detached { try EncryptedConfiguration.open(ConfigurationFile.read(url), password: password) }.value
                        self.confirm(title: "Import configuration?", message: "Apply the included profile keys, dictionary, snippets and preferences?") {
                            do { try self.sync.apply(value); self.sync.refresh(); self.notice("Configuration imported.") }
                            catch { self.notice(self.safeError(error)) }
                        }
                    }
                } catch { self.notice(self.safeError(error)) }
            }
        }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { clearExport() }
    private func clearExport() {
        if let exportURL { try? FileManager.default.removeItem(at: exportURL.deletingLastPathComponent()) }
        exportURL = nil; exportPassword = nil; linkExport = false
    }
    private func askPassword(creating: Bool, action: @escaping (String) -> Void) { action("") }
    private func confirm(title: String, message: String, action: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel)); alert.addAction(UIAlertAction(title: "Import", style: .default) { _ in action() })
        present(alert, animated: true)
    }
    private func safeError(_ error: Error) -> String { (error as? ConfigurationError)?.localizedDescription ?? "Couldn’t access the configuration file. Local settings are unchanged." }
    private func notice(_ message: String) {
        tableView.reloadData(); let alert = UIAlertController(title: "Configuration", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default)); present(alert, animated: true)
    }
}
