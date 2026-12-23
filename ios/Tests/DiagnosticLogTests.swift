import XCTest
@testable import vvhisper

final class DiagnosticLogTests: XCTestCase {
    func testKeyboardAndHostShareOneBoundedRecording() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let host = DiagnosticLog(root: root), keyboard = DiagnosticLog(root: root)
        let start = Date(timeIntervalSince1970: 1800000000)
        XCTAssertNil(try host.load())
        try host.start(at: start)
        XCTAssertThrowsError(try host.start())
        try keyboard.append(.hold, source: .keyboard, at: start.addingTimeInterval(-1))
        try keyboard.append(.liveFailed, source: .keyboard, at: start.addingTimeInterval(1), failure: .auth, http: 401)
        XCTAssertThrowsError(try keyboard.load()?.export(.json))
        try host.stop(at: start.addingTimeInterval(2))
        try keyboard.append(.firstAudio, source: .keyboard, at: start.addingTimeInterval(3))
        let report = try XCTUnwrap(DiagnosticLog(root: root).load())
        XCTAssertEqual(report.entries.map(\.event), [.started, .liveFailed, .stopped])
        XCTAssertEqual(report.entries[1].elapsedMS, 1000)
        for format in DiagnosticLog.Report.Format.allCases {
            let data = try report.export(format)
            let text = String(decoding: data, as: UTF8.self)
            for value in ["liveFailed","401","auth","keyboard","1000"] { XCTAssertTrue(text.contains(value)) }
            if format == .json {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                XCTAssertEqual(try decoder.decode(DiagnosticLog.Report.self, from: data).entries.count, 3)
            }
        }
        try host.start(at: start.addingTimeInterval(5))
        try keyboard.append(.firstAudio, source: .keyboard, at: start.addingTimeInterval(4))
        XCTAssertEqual(try host.load()?.entries.map(\.event), [.started])
        try host.stop()
        try host.clear()
        XCTAssertNil(try host.load())
    }

    func testEventLimitIncludesStopMarker() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = DiagnosticLog(root: root)
        try log.start()
        for _ in 0..<DiagnosticLog.limit { try log.append(.hold, source: .keyboard, at: Date()) }
        try log.stop()
        let report = try XCTUnwrap(log.load())
        XCTAssertEqual(report.entries.count, DiagnosticLog.limit)
        XCTAssertEqual(report.dropped, 2)
        XCTAssertEqual(report.entries.last?.event, .stopped)
    }

    @MainActor func testStartAndStopFromDiagnosticsPage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = DiagnosticLog(root: root)
        let page = DiagnosticLogViewController(log: log)
        page.loadViewIfNeeded()
        page.beginAppearanceTransition(true, animated: false)
        page.endAppearanceTransition()
        let button = IndexPath(row: 0, section: 0)
        page.tableView(page.tableView, didSelectRowAt: button)
        XCTAssertNil(try XCTUnwrap(log.load()).stopped)
        page.tableView(page.tableView, didSelectRowAt: button)
        XCTAssertNotNil(try log.load()?.stopped)
        XCTAssertEqual(page.numberOfSections(in: page.tableView), 3)
        XCTAssertEqual(page.tableView(page.tableView, numberOfRowsInSection: 1), 3)
    }
}
