import XCTest
@testable import vvhisper

final class SingleInstanceOwnershipTests: XCTestCase {
    func testExclusiveOwnershipAndReacquisition() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("instance.lock")
        var owner: SingleInstanceOwnership? = try SingleInstanceOwnership(url: url)
        XCTAssertTrue(owner!.acquired)
        XCTAssertFalse(try SingleInstanceOwnership(url: url).acquired)
        owner = nil
        XCTAssertTrue(try SingleInstanceOwnership(url: url).acquired)
    }

    func testInvalidLockPathFailsClosed() {
        XCTAssertThrowsError(try SingleInstanceOwnership(url: URL(fileURLWithPath: "/dev/null/instance.lock")))
    }
}
