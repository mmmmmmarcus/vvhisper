import CloudKit
import CryptoKit
import UIKit

/// Host-only CloudKit access. The keyboard uses protected local stores and never waits for iCloud.
@MainActor final class ICloudProfileSync {
    static let shared = ICloudProfileSync()
    struct Entry: Codable, Identifiable { var id: String; var name: String; var value: PublicProfile; var baseline: PublicProfile? }
    private struct State: Codable {
        var entries: [Entry] = []
        var selected: String?
        var owner: String?
        var enabled = false
    }
    private let container = CKContainer(identifier: "iCloud.com.vvhisper.ios")
    private var database: CKDatabase { container.privateCloudDatabase }
    private var state = State()
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private(set) var status = "iCloud sync is off."
    private(set) var busy = false
    private(set) var hasConflict = false
    private var pendingOwner: String?
    var accountChanged: Bool { pendingOwner != nil }
    var enabled: Bool { state.enabled }
    var entries: [Entry] { state.entries }
    var selected: String? { state.selected }
    var onChange: (() -> Void)?
    private var url: URL? { VoiceIPC.root?.appendingPathComponent("public-profiles.json") }
    enum Choice { case local, cloud }

    func start() {
        do {
            if let url, FileManager.default.fileExists(atPath: url.path) {
                state = try JSONDecoder().decode(State.self, from: Data(contentsOf: url))
                for entry in state.entries { try entry.value.validate(); try entry.baseline?.validate() }
            }
            if state.entries.isEmpty {
                let entry = Entry(id: UUID().uuidString, name: "Personal", value: try .capture())
                state.entries = [entry]; state.selected = entry.id; try persist()
            }
        } catch { status = "Couldn’t read saved profiles. Unlock your device and reopen vvhisper."; return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in if UIApplication.shared.applicationState == .active { self?.refresh() } }
        }
        refresh()
    }
    private func persist() throws {
        guard let url else { throw ConfigurationError.storage }
        try JSONEncoder().encode(state).write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
        var file = url; var values = URLResourceValues(); values.isExcludedFromBackup = true
        try file.setResourceValues(values)
    }
    private func checkpoint() throws {
        guard let index = state.entries.firstIndex(where: { $0.id == selected }) else { throw ConfigurationError.storage }
        state.entries[index].value = try .capture(); try persist()
    }
    func setEnabled(_ enabled: Bool) {
        generation = UUID(); task?.cancel(); task = nil; busy = false
        state.enabled = enabled; hasConflict = false
        do { try checkpoint(); status = enabled ? "Waiting to sync…" : "iCloud sync is off." }
        catch { status = "Couldn’t save sync preferences."; state.enabled = false }
        onChange?(); if state.enabled { refresh() }
    }
    /// Explicit account switch: archive the old cache, restore only the new account's cache,
    /// and never seed a different iCloud account with the previous account's profile.
    func useCurrentAccount() throws {
        guard !busy, let owner = pendingOwner, let root = VoiceIPC.root else { return }
        try checkpoint()
        if let previous = state.owner {
            try JSONEncoder().encode(state).write(to: root.appendingPathComponent("profiles-account-" + previous + ".json"), options: [.atomic, .completeFileProtectionUnlessOpen])
        }
        let nextURL = root.appendingPathComponent("profiles-account-" + owner + ".json")
        var next: State
        if FileManager.default.fileExists(atPath: nextURL.path) {
            next = try JSONDecoder().decode(State.self, from: Data(contentsOf: nextURL))
            guard next.owner == owner else { throw ConfigurationError.storage }
        } else {
            let entry = Entry(id: UUID().uuidString, name: "Personal", value: PublicProfile())
            next = State(entries: [entry], selected: entry.id, owner: owner, enabled: true)
        }
        guard let selected = next.entries.first(where: { $0.id == next.selected }) else { throw ConfigurationError.storage }
        for entry in next.entries { try entry.value.validate() }
        try selected.value.apply(); next.enabled = true
        state = next; pendingOwner = nil; hasConflict = false; try persist(); refresh()
    }
    func create(name: String) throws {
        guard !busy else { return }
        try checkpoint()
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80, state.entries.count < 100 else { throw ConfigurationError.invalidFile }
        let entry = Entry(id: UUID().uuidString, name: name, value: try .capture())
        state.entries.append(entry); state.selected = entry.id; try persist(); hasConflict = false; refresh()
    }
    func select(_ id: String) throws {
        guard !busy, id != selected, let entry = state.entries.first(where: { $0.id == id }) else { return }
        try checkpoint(); try entry.value.apply(); state.selected = id; try persist(); hasConflict = false; refresh()
    }
    func refresh(resolution: Choice? = nil) {
        guard !busy else { return }
        do { try checkpoint() } catch { status = "Couldn’t save local settings."; onChange?(); return }
        guard enabled else { status = "iCloud sync is off. Your profiles stay on this device."; onChange?(); return }
        guard !hasConflict || resolution != nil else { return }
        busy = true; status = "Syncing…"; onChange?()
        let generation = generation
        task = Task { [weak self] in
            guard let self else { return }
            defer { if self.generation == generation { self.busy = false; self.onChange?() } }
            do {
                guard try await container.accountStatus() == .available else {
                    status = "Sign in to iCloud in Settings to sync. Local changes are saved."; return
                }
                let user = try await container.userRecordID()
                let owner = SHA256.hash(data: Data(user.recordName.utf8)).map { String(format: "%02x", $0) }.joined()
                try Task.checkCancellation(); guard self.generation == generation else { return }
                if let previous = state.owner, previous != owner {
                    // Never upload the previous account's settings into a new account automatically.
                    pendingOwner = owner; state.enabled = false; status = "iCloud account changed. Sync is off; local profiles are preserved."; try persist(); return
                }
                state.owner = owner; try persist()
                guard let index = state.entries.firstIndex(where: { $0.id == self.selected }) else { return }
                let entry = state.entries[index], local = try PublicProfile.capture()
                let id = CKRecord.ID(recordName: entry.id)
                let record: CKRecord
                do { record = try await database.record(for: id) }
                catch let error as CKError where error.code == .unknownItem { record = CKRecord(recordType: "Profile", recordID: id) }
                var merged = local
                if let data = record["payload"] as? Data {
                    let remote = try JSONDecoder().decode(PublicProfile.self, from: data); try remote.validate()
                    switch resolution {
                    case .local: merged = local
                    case .cloud: merged = remote
                    case nil:
                        guard let base = entry.baseline else {
                            if remote != local { throw ConfigurationError.conflict }; break
                        }
                        merged = try PublicProfile.merge(base: base, local: local, remote: remote)
                    }
                } else if record.recordChangeTag != nil { throw ConfigurationError.invalidFile }
                try Task.checkCancellation(); guard self.generation == generation else { return }
                guard try PublicProfile.capture() == local else { throw ConfigurationError.conflict }
                record["payload"] = try JSONEncoder().encode(merged) as CKRecordValue
                record["name"] = entry.name as CKRecordValue
                let result = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
                _ = try result.saveResults[id]?.get()
                try Task.checkCancellation(); guard self.generation == generation else { return }
                guard try PublicProfile.capture() == local else { throw ConfigurationError.conflict }
                try merged.apply()
                state.entries[index].value = merged; state.entries[index].baseline = merged
                try persist(); hasConflict = false; status = "Up to date"
                try await discoverProfiles(generation: generation)
            } catch is CancellationError { }
            catch ConfigurationError.conflict { hasConflict = true; status = "This profile changed on both devices. Choose which values to keep." }
            catch let error as CKError where error.code == .serverRecordChanged { hasConflict = true; status = "The cloud profile changed. Sync again to compare the latest values." }
            catch { status = "Couldn’t sync. Local changes are saved; try again when iCloud is available." }
        }
    }
    private func discoverProfiles(generation: UUID) async throws {
        var page = try await database.records(matching: CKQuery(recordType: "Profile", predicate: NSPredicate(value: true)), resultsLimit: 100)
        while true {
            for (_, result) in page.matchResults {
                let record = try result.get()
                guard let data = record["payload"] as? Data, let name = record["name"] as? String, name.count <= 80 else { continue }
                let value = try JSONDecoder().decode(PublicProfile.self, from: data); try value.validate()
                guard generation == self.generation else { return }
                if let index = state.entries.firstIndex(where: { $0.id == record.recordID.recordName }) {
                    // Unselected, unedited profiles can receive cloud updates without touching active settings.
                    if state.entries[index].id != selected, state.entries[index].baseline == state.entries[index].value {
                        state.entries[index] = Entry(id: record.recordID.recordName, name: name, value: value, baseline: value)
                    }
                } else if state.entries.count < 100 {
                    state.entries.append(Entry(id: record.recordID.recordName, name: name, value: value, baseline: value))
                }
            }
            guard let cursor = page.queryCursor else { break }
            page = try await database.records(continuingMatchFrom: cursor, resultsLimit: 100)
        }
        try persist()
    }
}
