import UIKit

/// Shared presentation for menu pages. Only this boundary translates table
/// coordinates, so a change to the menu cannot split rendering from selection.
class SettingsTableViewController: UITableViewController {
    let page: SettingsPage
    private let sections: [SettingsSection]

    init(page: SettingsPage) {
        self.page = page; sections = page.sections
        super.init(style: .insetGrouped)
        title = page.rawValue
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.backButtonDisplayMode = .minimal
        tableView.accessibilityIdentifier = page == .home ? "settings" : "settings.page.\(page)"
        tableView.rowHeight = UITableView.automaticDimension; tableView.estimatedRowHeight = 54
    }
    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections[section].header }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { sections[section].footer }
    final func row(at path: IndexPath) -> SettingsRow { sections[path.section].rows[path.row] }
    final func path(to row: SettingsRow) -> IndexPath? {
        for (s, section) in sections.enumerated() {
            if let r = section.rows.firstIndex(of: row) { return IndexPath(row: r, section: s) }
        }
        return nil
    }
    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        // System list content can grow to multiple lines. The minimum only
        // applies to shorter rows; a stepper or accessibility text may be taller.
        if !cell.contentView.constraints.contains(where: { $0.identifier == "settings.minimumHeight" }) {
            let minimum = cell.contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
            minimum.identifier = "settings.minimumHeight"; minimum.priority = .init(999); minimum.isActive = true
        }
    }
}
