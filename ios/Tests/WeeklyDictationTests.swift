import XCTest
import StoreKit
import StoreKitTest
@testable import vvhisper

final class WeeklyDictationTests: XCTestCase {
    func testCounting() {
        XCTAssertEqual(WeeklyDictation.units("你好 vvhisper！2027 年，don't stop. 👨‍👩‍👧"), 7)
        XCTAssertEqual(WeeklyDictation.units("😀 1️⃣ ！！！\n"), 0)
        XCTAssertEqual(WeeklyDictation.units("价格 9.90 元 １２３"), 5)
        XCTAssertEqual(WeeklyDictation.units("𠀀中文Hello世界"), 6)
    }

    @MainActor func testDeniedAdmissionNeverLoadsCachedProviderKeys() async throws {
        let failed = expectation(description: "Denied before acquiring provider credentials")
        let stream = DirectSpeechStream(onEvent: { event in
            if case .failed(.quota) = event { failed.fulfill() }
        }, loadKeys: {
            XCTFail("Denied hold requested direct keys")
            throw CancellationError()
        })
        stream.admission = Task { throw ServiceSession.ServiceError.quota }
        stream.start(DirectSpeechStream.request(refined: false, key: "test"), appID: "", context: nil,
                     removeFillers: true, twoPass: false)
        await fulfillment(of: [failed], timeout: 2)
    }

    func testQuota() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let name = UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let meter = WeeklyDictation(root: root, defaults: defaults, zone: TimeZone(identifier: "Asia/Shanghai")!)
        let sunday = ISO8601DateFormatter().date(from: "2027-01-03T15:59:59Z")!
        let id = UUID()
        XCTAssertTrue(try meter.commit(id: id, units: 499, at: sunday).allowed)
        XCTAssertEqual(try meter.commit(id: id, units: 499, at: sunday).used, 499)
        let end = try meter.commit(id: UUID(), units: 80, at: sunday)
        XCTAssertEqual(end.used, 500)
        XCTAssertFalse(end.allowed)
        XCTAssertEqual(end.reset, sunday.addingTimeInterval(1))
        defaults.set(sunday.timeIntervalSince1970 + 0.5, forKey: WeeklyDictation.proKey)
        XCTAssertTrue(try meter.status(at: sunday).allowed)
        XCTAssertFalse(try meter.status(at: sunday.addingTimeInterval(0.5)).allowed)
        XCTAssertEqual(try meter.status(at: end.reset).used, 0)
    }

    @MainActor func testSubscription() async throws {
        let session = try SKTestSession(configurationFileNamed: "Pro")
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }
        let store = ProSubscription.shared
        store.start()
        await store.load()
        XCTAssertEqual(store.products.map(\.id), ProSubscription.ids)
        let product = try XCTUnwrap(store.products.last)
        // Inject the purchase through StoreKitTest, without requiring a
        // foreground scene or an interactive Apple account sheet in XCTest.
        let transaction = try await session.buyProduct(identifier: product.id)
        await transaction.finish()
        try await waitForPlan(true, store: store)
        XCTAssertEqual(store.usage?.pro, true)
        let purchase = try XCTUnwrap(session.allTransactions().last)
        try session.refundTransaction(identifier: purchase.identifier)
        try await waitForPlan(false, store: store)
        XCTAssertEqual(store.usage?.pro, false)
        XCTAssertFalse(try WeeklyDictation().status().pro)
    }

    @MainActor private func waitForPlan(_ pro: Bool, store: ProSubscription) async throws {
        for _ in 0..<100 {
            if store.usage?.pro == pro { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        await store.refresh()
    }
}
