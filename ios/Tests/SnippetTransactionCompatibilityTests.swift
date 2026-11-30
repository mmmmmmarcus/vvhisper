import XCTest
@testable import vvhisper

final class SnippetTransactionCompatibilityTests: XCTestCase {
    // A hand-authored v1 file, independent of today's encoder. Deliberately not
    // sorted by abbreviation; the file's order is also the keyboard's order.
    private let legacy = #"{"version":1,"records":[{"id":"00000000-0000-0000-0000-000000000001","revision":"00000000-0000-0000-0000-000000000011","abbreviation":"Zed","content":"  A\r\nB  "},{"id":"00000000-0000-0000-0000-000000000002","revision":"00000000-0000-0000-0000-000000000012","abbreviation":"alpha","content":"two"}]}"#

    private func withLegacyFile(_ body: (SnippetStore, URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("records.json")
        try Data(legacy.utf8).write(to: file)
        try body(SnippetStore(directory: dir), file)
    }

    func testV1EditKeepsWireKeysStableIDsAndStoredOrder() throws {
        try withLegacyFile { store, file in
            let records = try store.load()
            XCTAssertEqual(records.map(\.abbreviation), ["Zed", "alpha"])
            let original = try XCTUnwrap(records.first)
            XCTAssertEqual(original.content, "  A\r\nB  ")
            let edited = try store.save(abbreviation: "zED", content: "new", replacing: original)
            XCTAssertEqual(edited.id, original.id)
            XCTAssertNotEqual(edited.revision, original.revision)
            let data = try Data(contentsOf: file)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(Set(json.keys), ["version", "records"])
            XCTAssertEqual(json["version"] as? Int, 1)
            let rows = try XCTUnwrap(json["records"] as? [[String: String]])
            XCTAssertEqual(rows.map { $0["id"] }, records.map { $0.id.uuidString })
            XCTAssertEqual(try XCTUnwrap(rows.first), ["id": original.id.uuidString, "revision": edited.revision.uuidString,
                                                     "abbreviation": "zED", "content": "new"])
            try store.delete(edited)
            XCTAssertEqual(try store.load(), Array(records.dropFirst()))
        }
    }

    func testRejectedMutationsLeaveV1FileByteIdentical() throws {
        try withLegacyFile { store, file in
            let original = try XCTUnwrap(store.load().first)
            let stale = Snippet(id: original.id, revision: UUID(), abbreviation: original.abbreviation, content: original.content)
            for (abbr, content, error): (String, String, SnippetError) in [
                ("@", "", .callMarker), ("ALPHA", "", .duplicate), ("free", " \n", .contentRequired), ("free", "valid", .stale)
            ] {
                XCTAssertThrowsError(try store.save(abbreviation: abbr, content: content, replacing: stale)) {
                    XCTAssertEqual($0 as? SnippetError, error)
                }
                XCTAssertEqual(try Data(contentsOf: file), Data(legacy.utf8))
            }
            XCTAssertThrowsError(try store.delete(stale)) { XCTAssertEqual($0 as? SnippetError, .stale) }
            XCTAssertEqual(try Data(contentsOf: file), Data(legacy.utf8))
        }
    }
}
