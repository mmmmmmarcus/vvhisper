import Foundation
import SQLite3

/// The host controls recording. SQLite serializes the host and all keyboard processes.
/// No free-form strings from the editor, network or microphone enter this API.
struct DiagnosticLog: Sendable {
    enum Event: String, Codable, Sendable {
        case started, stopped, activationStarted, microphoneDenied, activationFailed, ready
        case keyboardOpened, keyboardClosed, hold, busy, compositionPending, fullAccessMissing, activationRequired
        case modeFastest, modeBalanced, modePolished
        case captureRestarted, silentInput, inputStalled, signalDetected
        case captureStarted, firstAudio, captureFailed, released, translate, send, cancelled
        case waitingForKeys, warmupFailed, leaseResponse, refreshScheduled, refreshUnavailable, refreshStarted, refreshFinished
        case enrollment, renewal, liveConnecting, refinedConnecting, authorizationFailed
        case liveFirstText, liveFinal, liveEmpty, refinedFinal, refinedEmpty, liveFailed, refinedFailed
        case retryStarted, retryFailed, retryFinal, retryEmpty, polishStarted, polishFinished, polishTimeout
        case noAudio, noSpeech, textReady, failed, destinationChanged, commitAcknowledged, commitTimeout
    }
    enum Source: String, Codable, Sendable { case app, keyboard }
    struct Entry: Codable, Sendable {
        let elapsedMS: Int
        let source: Source
        let event: Event
        let failure: DictationFailureKind?
        let path: DictationTiming.Path?
        let httpStatus: Int?
    }
    struct Report: Codable, Sendable {
        let version: String
        let build: String
        let system: String
        let started: Date
        var stopped: Date?
        var entries: [Entry] = []
        var dropped = 0
        enum Format: String, CaseIterable { case md, json, txt }
        func export(_ format: Format) throws -> Data {
            guard let stopped else { throw Failure.unavailable }
            if format == .json {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
                return try encoder.encode(self)
            }
            let iso = ISO8601DateFormatter()
            let md = format == .md
            var rows = [(md ? "# " : "") + "vvhisper diagnostics", "",
                        "Version \(version) (\(build)) · iOS \(system)", "",
                        "\(iso.string(from: started)) – \(iso.string(from: stopped))", "",
                        "Events: \(entries.count) · Omitted: \(dropped)", ""]
            rows.append(md ? "| ms | Source | Event | Failure | Path | HTTP |" : "ms\tSource\tEvent\tFailure\tPath\tHTTP")
            if md { rows.append("| ---: | --- | --- | --- | --- | ---: |") }
            for e in entries {
                let values = [String(e.elapsedMS), e.source.rawValue, e.event.rawValue, e.failure?.rawValue ?? "-",
                              e.path?.rawValue ?? "-", e.httpStatus.map(String.init) ?? "-"]
                rows.append(md ? "| " + values.joined(separator: " | ") + " |" : values.joined(separator: "\t"))
            }
            return Data((rows.joined(separator: "\n") + "\n").utf8)
        }
    }
    enum Failure: Error { case unavailable }
    static let limit = 2000
    static var shared: Self { Self(root: VoiceIPC.root) }
    private static let queue = DispatchQueue(label: "com.vvhisper.diagnostics", qos: .utility)
    let root: URL?

    static func record(_ event: Event, failure: DictationFailureKind? = nil, path: DictationTiming.Path? = nil, http: Int? = nil) {
        let now = Date()
        queue.async {
            let source: Source = Bundle.main.bundleURL.pathExtension == "appex" ? .keyboard : .app
            try? shared.append(event, source: source, at: now, failure: failure, path: path, http: http)
        }
    }

    private func database<T>(create: Bool = false, _ body: (OpaquePointer) throws -> T) throws -> T {
        guard let root else { throw Failure.unavailable }
        var folder = root.appendingPathComponent("Diagnostics", isDirectory: true)
        if create {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
        }
        let file = folder.appendingPathComponent("events.sqlite")
        guard create || FileManager.default.fileExists(atPath: file.path) else { throw Failure.unavailable }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | (create ? SQLITE_OPEN_CREATE : 0)
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(file.path, &handle, flags, nil) == SQLITE_OK, let db = handle else { throw Failure.unavailable }
        sqlite3_busy_timeout(db, 300)
        if create {
            try execute(db, "CREATE TABLE IF NOT EXISTS session (metadata TEXT, active INTEGER); CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY, time REAL, data TEXT)")
        }
        return try body(db)
    }
    private func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.unavailable }
    }
    private func read<T: Decodable>(_ db: OpaquePointer, _ sql: String, as type: T.Type) throws -> [T] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Failure.unavailable }
        var rows: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return rows }
            guard rc == SQLITE_ROW, let raw = sqlite3_column_text(stmt, 0),
                  let data = Data(base64Encoded: String(cString: raw)) else { throw Failure.unavailable }
            rows.append(try JSONDecoder().decode(type, from: data))
        }
    }
    private func encoded(_ value: some Encodable) throws -> String {
        try JSONEncoder().encode(value).base64EncodedString()
    }
    func start(at date: Date = Date()) throws {
        let info = Bundle.main.infoDictionary ?? [:]
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let report = Report(version: info["CFBundleShortVersionString"] as? String ?? "-",
                            build: info["CFBundleVersion"] as? String ?? "-",
                            system: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", started: date)
        try database(create: true) { db in
            try execute(db, "BEGIN IMMEDIATE")
            guard try read(db, "SELECT metadata FROM session WHERE active=1", as: Report.self).isEmpty else { throw Failure.unavailable }
            try execute(db, "DELETE FROM events; DELETE FROM session; INSERT INTO session VALUES ('\(try encoded(report))',1)")
            try insert(db, Entry(elapsedMS: 0, source: .app, event: .started, failure: nil, path: nil, httpStatus: nil), at: date)
            try execute(db, "COMMIT")
        }
    }
    private func insert(_ db: OpaquePointer, _ entry: Entry, at date: Date) throws {
        try execute(db, """
            INSERT INTO events(time,data) VALUES (\(date.timeIntervalSinceReferenceDate),'\(try encoded(entry))');
            DELETE FROM events WHERE id <= last_insert_rowid() - \(Self.limit);
            """)
    }
    func append(_ event: Event, source: Source, at date: Date, failure: DictationFailureKind? = nil,
                path: DictationTiming.Path? = nil, http: Int? = nil) throws {
        try database { db in
            try execute(db, "BEGIN IMMEDIATE")
            guard let report = try read(db, "SELECT metadata FROM session WHERE active=1", as: Report.self).first,
                  date >= report.started else { return }
            let entry = Entry(elapsedMS: Int(date.timeIntervalSince(report.started) * 1000), source: source,
                              event: event, failure: failure, path: path, httpStatus: http)
            try insert(db, entry, at: date)
            try execute(db, "COMMIT")
        }
    }
    func stop(at date: Date = Date()) throws {
        try Self.queue.sync {
            try database { db in
                try execute(db, "BEGIN IMMEDIATE")
                guard var report = try read(db, "SELECT metadata FROM session WHERE active=1", as: Report.self).first else { throw Failure.unavailable }
                report.stopped = date
                let entry = Entry(elapsedMS: max(0,Int(date.timeIntervalSince(report.started)*1000)), source: .app,
                                  event: .stopped, failure: nil, path: nil, httpStatus: nil)
                try insert(db, entry, at: date)
                try execute(db, "UPDATE session SET active=0,metadata='\(try encoded(report))'; COMMIT")
            }
        }
    }
    func load() throws -> Report? {
        guard let root else { throw Failure.unavailable }
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("Diagnostics/events.sqlite").path) else { return nil }
        return try database { db in
            try execute(db, "BEGIN")
            guard var report = try read(db, "SELECT metadata FROM session", as: Report.self).first else { return nil }
            report.entries = try read(db, "SELECT data FROM events ORDER BY time,id", as: Entry.self)
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db,"SELECT coalesce(min(id)-1,0) FROM events",-1,&stmt,nil) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_ROW else { throw Failure.unavailable }
            report.dropped = Int(sqlite3_column_int64(stmt,0))
            return report
        }
    }
    func clear() throws {
        try database { db in
            try execute(db, "BEGIN IMMEDIATE; DELETE FROM events; DELETE FROM session; COMMIT")
        }
    }
}
