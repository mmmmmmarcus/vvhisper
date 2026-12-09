import XCTest
@testable import vvhisper

final class RetiredModelCleanupTests: XCTestCase {
    func testUpgradeRemovesOnlyRetiredArtifactsAndIsRepeatable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("SenseVoice-int8/background-partial"), withIntermediateDirectories: true)
        for name in ["sensevoice-result.json", "DictationRecent.json", "profile.json"] {
            try Data("fixture".utf8).write(to: root.appendingPathComponent(name))
        }
        RetiredModelCleanup.removeArtifacts(in: root)
        RetiredModelCleanup.removeArtifacts(in: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("SenseVoice-int8").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("sensevoice-result.json").path))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("DictationRecent.json")), Data("fixture".utf8))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("profile.json")), Data("fixture".utf8))
    }
}
