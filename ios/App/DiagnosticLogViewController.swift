import UIKit

@MainActor final class DiagnosticLogViewController: UITableViewController {
    private let log: DiagnosticLog
    private var report: DiagnosticLog.Report?
    private var recording: Bool { report != nil && report?.stopped == nil }
    private var timer: Timer?
    init(log: DiagnosticLog = .shared) {
        self.log = log
        super.init(style: .insetGrouped)
        title = "Diagnostics"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        timer?.invalidate(); timer = nil
    }
    private func refresh() {
        do { report = try log.load() }
        catch { showFailure(); return }
        tableView.reloadData()
        timer?.invalidate()
        if recording {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.recording else { return }
                    self.tableView.cellForRow(at: IndexPath(row: 0, section: 0))?.detailTextLabel?.text = self.detail
                }
            }
        }
    }
    private var detail: String {
        guard let report else { return "Ready to capture diagnostic events" }
        if report.stopped != nil { return "\(report.entries.count) events · Recording stopped" }
        let seconds = max(0, Int(Date().timeIntervalSince(report.started)))
        return String(format: "Recording · %02d:%02d", seconds/60, seconds%60)
    }
    override func numberOfSections(in tableView: UITableView) -> Int { report?.stopped == nil ? 1 : 3 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 1 ? DiagnosticLog.Report.Format.allCases.count : 1
    }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 1 ? "Export log" : nil
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch section {
        case 0: return "Start recording, switch to any app and reproduce the issue with vvhisper. Return here to stop and export. Only vvhisper events, timing and error categories are saved locally. No audio, typed text, transcripts or credentials. The latest 2,000 events are kept."
        case 1: return "Choose a format to share or save a file. JSON is recommended for debugging."
        default: return nil
        }
    }
    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.detailTextLabel?.numberOfLines = 0
        switch path.section {
        case 0:
            cell.textLabel?.text = recording ? "Stop Recording" : "Start Recording"
            cell.detailTextLabel?.text = detail
            cell.imageView?.image = UIImage(systemName: recording ? "stop.circle.fill" : "record.circle")
            cell.accessibilityIdentifier = recording ? "diagnostics.stop" : "diagnostics.start"
        case 1:
            let format = DiagnosticLog.Report.Format.allCases[path.row]
            cell.textLabel?.text = ["Markdown (.md)", "JSON (.json)", "Plain Text (.txt)"][path.row]
            cell.imageView?.image = UIImage(systemName: "square.and.arrow.up")
            cell.accessibilityIdentifier = "diagnostics.export." + format.rawValue
        default:
            cell.textLabel?.text = "Delete Recording"
            cell.imageView?.image = UIImage(systemName: "trash")
        }
        cell.tintColor = path.section == 2 || (path.section == 0 && recording) ? .systemRed : .systemBlue
        cell.textLabel?.textColor = cell.tintColor
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        if path.section == 1 { share(DiagnosticLog.Report.Format.allCases[path.row], at: path); return }
        if recording || report == nil { changeRecording(delete: false); return }
        let delete = path.section == 2
        let alert = UIAlertController(title: delete ? "Delete recording?" : "Replace previous recording?",
                                      message: "The previous log will be deleted from vvhisper.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: delete ? "Delete" : "Replace", style: .destructive) { [weak self] _ in
            self?.changeRecording(delete: delete)
        })
        present(alert, animated: true)
    }
    private func changeRecording(delete: Bool) {
        do {
            if delete { try log.clear() }
            else if recording { try log.stop() }
            else {
                try log.start()
                if !VoiceConfiguration.microphoneAllowed { DiagnosticLog.record(.microphoneDenied) }
                else if ServiceSession.baseURL != nil && !ServiceSession.isEnrolled { DiagnosticLog.record(.activationRequired) }
                else { DiagnosticLog.record(.ready) }
            }
            refresh()
        } catch { showFailure() }
    }
    private func share(_ format: DiagnosticLog.Report.Format, at path: IndexPath) {
        guard let report else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            let data = try report.export(format)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("vvhisper-\(report.build)-\(Int(report.started.timeIntervalSince1970)).\(format.rawValue)")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = tableView
            sheet.popoverPresentationController?.sourceRect = tableView.rectForRow(at: path)
            sheet.completionWithItemsHandler = { _,_,_,_ in try? FileManager.default.removeItem(at: folder) }
            present(sheet, animated: true)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            showFailure()
        }
    }
    private func showFailure() {
        let alert = UIAlertController(title: "Diagnostics unavailable", message: "Unlock your device and try again.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
