import XCTest
@testable import vvhisper

final class PersonalBigramTests: XCTestCase {
    func testFrequencyThenRecencyAndThreshold() {
        var model = PersonalBigram()
        model.learn("今天", "开会")
        XCTAssertEqual(model.suggestions(after: "今天"), [])
        for word in ["开会", "吃饭", "回家", "出门", "English", "ABC", "123", "我。", ""] {
            model.learn("今天", word); model.learn("今天", word)
        }
        XCTAssertEqual(model.suggestions(after: "今天"), ["开会", "出门", "回家"])
        XCTAssertTrue(model.suggestions(after: "明天").isEmpty)
        XCTAssertFalse(PersonalBigram.accepts(String(repeating: "我", count: 17)))
    }

    func testPersistenceAndResetWhileLearningIsOff() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        func read(_ store: PersonalBigramStore, token: Int) async -> [String] {
            await withCheckedContinuation { reply in
                store.update(resetToken: token, word: "少数派") { reply.resume(returning: $0) }
            }
        }
        let store = PersonalBigramStore(directory: directory)
        for _ in 0..<2 { store.update(resetToken: 0, previous: "少数派", word: "编辑部") }
        let first = await read(store, token: 0)
        XCTAssertEqual(first, ["编辑部"])
        let reopened = PersonalBigramStore(directory: directory)
        let saved = await read(reopened, token: 0)
        XCTAssertEqual(saved, first)
        reopened.update(resetToken: 1)
        let cleared = await read(reopened, token: 1)
        XCTAssertTrue(cleared.isEmpty)
        let again = await read(PersonalBigramStore(directory: directory), token: 1)
        XCTAssertTrue(again.isEmpty)
    }
}
