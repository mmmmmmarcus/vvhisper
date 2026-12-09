import UIKit

/// Public sync has no JSON picker, provider names, or key controls.
final class ConfigurationTransferViewController: UITableViewController {
    private let sync = ICloudProfileSync.shared
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Sync"
        tableView.rowHeight = UITableView.automaticDimension; tableView.estimatedRowHeight = 60
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sync.onChange = { [weak self] in self?.tableView.reloadData() }
        sync.refresh(); tableView.reloadData()
    }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); sync.onChange = nil }
    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 2 + (sync.accountChanged ? 1 : sync.hasConflict ? 2 : 0) : 3
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Syncing States" : "Syncing Options"
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 1 ? "Profiles, dictionary and snippets sync privately through your iCloud account. Your keyboard works offline. Open vvhisper on each device to receive changes." : nil
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.text = path.section == 0
            ? ["iCloud Sync", sync.status, sync.accountChanged ? "Use This iCloud Account" : "Keep This Device’s Values", "Keep iCloud Values"][path.row]
            : ["Choose Profile", "Create New Profile", "Sync Now"][path.row]
        if path.section == 0 && path.row == 0 {
            let toggle = UISwitch(); toggle.isOn = sync.enabled
            toggle.addAction(UIAction { [weak self] _ in self?.sync.setEnabled(toggle.isOn) }, for: .valueChanged)
            cell.accessoryView = toggle; cell.selectionStyle = .none
        } else if path.section == 0 && path.row == 1 {
            cell.selectionStyle = .none; cell.textLabel?.textColor = .secondaryLabel
        } else { cell.isUserInteractionEnabled = !sync.busy }
        if path.section == 1 && path.row < 2 { cell.accessoryType = .disclosureIndicator }
        if path.section == 1 && path.row == 0 { cell.detailTextLabel?.text = sync.entries.first(where: { $0.id == sync.selected })?.name }
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        switch (path.section, path.row) {
        case (0, 2):
            if sync.accountChanged {
                let alert = UIAlertController(title: "Use This iCloud Account?", message: "Start a separate set of profiles for this account. Previous profiles are preserved on this device and won’t be uploaded to the new account.", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                alert.addAction(UIAlertAction(title: "Continue", style: .default) { [weak self] _ in self?.run { try self?.sync.useCurrentAccount() } })
                present(alert, animated: true)
            } else { sync.refresh(resolution: .local) }
        case (0, 3): sync.refresh(resolution: .cloud)
        case (1, 0):
            let picker = UIAlertController(title: "Choose Profile", message: nil, preferredStyle: .actionSheet)
            for entry in sync.entries { picker.addAction(UIAlertAction(title: entry.name, style: .default) { [weak self] _ in self?.run { try self?.sync.select(entry.id) } }) }
            picker.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            picker.popoverPresentationController?.sourceView = tableView.cellForRow(at: path)
            present(picker, animated: true)
        case (1, 1):
            let alert = UIAlertController(title: "Create New Profile", message: "Starts with your current settings.", preferredStyle: .alert)
            alert.addTextField { $0.placeholder = "Profile name" }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Create", style: .default) { [weak self, weak alert] _ in
                self?.run { try self?.sync.create(name: alert?.textFields?.first?.text ?? "") }
            })
            present(alert, animated: true)
        case (1, 2): sync.refresh()
        default: break
        }
    }
    private func run(_ action: () throws -> Void) {
        do { try action(); tableView.reloadData() }
        catch {
            let alert = UIAlertController(title: "Couldn’t Update Profile", message: "Check the name and try again. Your saved profile is preserved.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default)); present(alert, animated: true)
        }
    }
}
