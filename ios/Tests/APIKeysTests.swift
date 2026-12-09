import XCTest
import UIKit
@testable import vvhisper

@MainActor final class APIKeysTests: XCTestCase {
    private func field(_ controller: APIKeysViewController, section: Int) throws -> UITextField {
        let cell = controller.tableView(controller.tableView, cellForRowAt: IndexPath(row: 0, section: section))
        return try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? UITextField }.first)
    }
    func testNewUserCanSaveOneKeyWithoutProfile() throws {
        var stored = PortableConfiguration.Credentials()
        let controller = APIKeysViewController(load: { stored }, save: { stored = $0 })
        controller.loadViewIfNeeded()
        let seed = try field(controller, section: 0)
        XCTAssertTrue(seed.isSecureTextEntry); XCTAssertNil(seed.text?.nonempty)
        seed.text = " fixture-seed "
        controller.saveKeys()
        XCTAssertEqual(stored.seedASR, "fixture-seed"); XCTAssertNil(stored.polishing)
    }
    func testImportedKeysPopulateAndStaleProfileCannotBeOverwritten() throws {
        var stored = PortableConfiguration.Credentials(seedASR: "imported-seed", polishing: "imported-ark")
        var saves = 0
        let controller = APIKeysViewController(load: { stored }, save: { _ in saves += 1 })
        controller.loadViewIfNeeded()
        XCTAssertEqual(try field(controller, section: 0).text, "imported-seed")
        XCTAssertEqual(try field(controller, section: 1).text, "imported-ark")
        stored.seedASR = "synced-seed"
        controller.saveKeys(); XCTAssertEqual(saves, 0)
    }
    func testInvalidKeyDoesNotSave() throws {
        var saves = 0
        let controller = APIKeysViewController(load: { .init() }, save: { _ in saves += 1 })
        controller.loadViewIfNeeded(); try field(controller, section: 0).text = "invalid key"
        controller.saveKeys(); XCTAssertEqual(saves, 0)
    }
}
private extension String { var nonempty: String? { isEmpty ? nil : self } }
