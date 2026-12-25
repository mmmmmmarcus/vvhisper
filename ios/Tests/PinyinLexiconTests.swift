import XCTest
@testable import vvhisper

/// Real-engine checks for the bundled dictionaries, grammar model, mixed words,
/// local learning and fuzzy spelling. Learning is off by default in this host.
@MainActor
final class PinyinLexiconTests: XCTestCase {
    private func action(_ action: PinyinEngine.Action, context: String? = nil) async -> PinyinEngine.Snapshot {
        await withCheckedContinuation { continuation in
            PinyinEngine.shared.perform(action, context: context) { continuation.resume(returning: $0) }
        }
    }
    private func type(_ text: String, context: String? = nil) async -> PinyinEngine.Snapshot {
        var result = await action(.clear)
        for byte in text.utf8 { result = await action(.key(Int32(byte)), context: context) }
        return result
    }
    private func configure(learning: Bool = false, fuzzy: Bool = false, grammar: Bool = true, token: Int) async {
        PinyinEngine.shared.configure(.init(learning: learning, fuzzy: fuzzy, grammar: grammar, learningResetToken: token))
        _ = await action(.clear)
    }
    private var savedToken: Int { UserDefaults.standard.integer(forKey: "pinyinLearningResetToken") }
    /// Choose `word` one character at a time from the browsable candidate list.
    private func compose(_ spelling: String, as word: String) async throws -> String {
        var snapshot = await type(spelling), committed = ""
        for character in word {
            let batch: PinyinEngine.CandidateBatch? = await withCheckedContinuation { continuation in
                PinyinEngine.shared.candidates(after: 0, revision: snapshot.revision) { continuation.resume(returning: $0) }
            }
            let index = try XCTUnwrap(batch?.texts.firstIndex(of: String(character)))
            snapshot = await action(.chooseAbsolute(index))
            committed += snapshot.committed
        }
        XCTAssertTrue(snapshot.input.isEmpty)
        return committed
    }

    override func tearDown() async throws {
        await configure(token: savedToken)
        _ = await action(.clear)
    }

    func testGrammarModelChoosesSentenceByContext() async {
        // Each of these converted wrongly from word frequency alone.
        for (spelling, expected) in [("chengdukejiguan", "成都科技馆"), ("woyounengshuohuale", "我又能说话了"),
                                     ("dangnongduguogaoshi", "当浓度过高时"), ("wozhidaole", "我知道了")] {
            let snapshot = await type(spelling)
            XCTAssertEqual(snapshot.candidates.first, expected, spelling)
            XCTAssertEqual(snapshot.commitPreview, expected, spelling)
        }
    }

    func testSentencePredictionCanBeTurnedOff() async {
        await configure(grammar: false, token: savedToken)
        let plain = await type("chengdukejiguan")
        XCTAssertNotEqual(plain.candidates.first, "成都科技馆")
        XCTAssertFalse(plain.candidates.isEmpty)
        await configure(token: savedToken)
        let ranked = await type("chengdukejiguan")
        XCTAssertEqual(ranked.candidates.first, "成都科技馆")
    }

    func testPreviousCommitIsContextOnlyWhenStillBeforeCaret() async {
        func second(context: String?) async -> String? {
            let first = await type("tuijian")
            XCTAssertEqual(first.candidates.first, "推荐")
            let committed = await action(.choose(0))
            XCTAssertEqual(committed.committed, "推荐")
            var result = PinyinEngine.Snapshot()
            // Housekeeping between words carries no context and must not drop it.
            _ = await action(.prepare)
            for byte in "nage".utf8 { result = await action(.key(Int32(byte)), context: context) }
            _ = await action(.clear)
            return result.candidates.first
        }
        let continued = await second(context: "我想请你推荐")
        XCTAssertEqual(continued, "哪个")
        // The caret moved, or other text arrived: the old commit must not steer ranking.
        let moved = await second(context: "别处的文字")
        let unknown = await second(context: nil)
        let fresh = await type("nage")
        XCTAssertEqual(moved, fresh.candidates.first)
        XCTAssertEqual(unknown, fresh.candidates.first)
        XCTAssertNotEqual(fresh.candidates.first, "哪个")
    }

    func testRecentVocabularyAndGlossary() async {
        for (spelling, expected) in [("fenweibiancheng", "氛围编程"), ("shangxiawengongcheng", "上下文工程"),
                                     ("xiangliangshujuku", "向量数据库"), ("jushenzhineng", "具身智能"),
                                     ("zouchashejigao", "走查设计稿")] {
            let snapshot = await type(spelling)
            XCTAssertEqual(snapshot.candidates.first, expected, spelling)
        }
    }

    func testMixedChineseEnglishWords() async {
        let stock = await type("agu")
        XCTAssertTrue(stock.candidates.contains("A股"))
        let shirt = await type("txu")
        XCTAssertEqual(shirt.candidates.first, "T恤")
        let drive = await type("upan")
        XCTAssertEqual(drive.candidates.first, "U盘")
        // The mixed table never offers its words as one-letter abbreviations.
        let letter = await type("x")
        XCTAssertFalse(letter.candidates.contains { $0.unicodeScalars.contains { $0.isASCII } })
    }

    func testLearningRanksChosenNameUntilCleared() async throws {
        let name = "费浩霖", spelling = "feihaolin"
        await configure(learning: true, token: savedToken + 1)
        let before = await type(spelling)
        XCTAssertNotEqual(before.candidates.first, name)
        let composed = try await compose(spelling, as: name)
        XCTAssertEqual(composed, name)
        let learned = await type(spelling)
        XCTAssertEqual(learned.candidates.first, name)
        XCTAssertEqual(learned.commitPreview, name)

        // Turning learning off ignores what was learned without deleting it.
        await configure(learning: false, token: savedToken)
        let disabled = await type(spelling)
        XCTAssertNotEqual(disabled.candidates.first, name)
        await configure(learning: true, token: savedToken)
        let restored = await type(spelling)
        XCTAssertEqual(restored.candidates.first, name)

        await configure(learning: true, token: savedToken + 1)
        let cleared = await type(spelling)
        XCTAssertNotEqual(cleared.candidates.first, name)
        XCTAssertNil(cleared.error)
    }

    func testRepairProbesAndStaticTypingNeverLearn() async throws {
        // Default host configuration: choosing a name must leave ranking unchanged.
        let name = "费浩霖", spelling = "feihaolin"
        await configure(token: savedToken)
        let composed = try await compose(spelling, as: name)
        XCTAssertEqual(composed, name)
        let after = await type(spelling)
        XCTAssertNotEqual(after.candidates.first, name)
    }

    func testFuzzySpellingIsOptIn() async {
        let exact = await type("zisi")
        XCTAssertEqual(exact.candidates.first, "自私")
        XCTAssertFalse(exact.candidates.contains("只是"))
        await configure(fuzzy: true, token: savedToken)
        let fuzzy = await type("zisi")
        XCTAssertTrue(fuzzy.candidates.contains("只是"))
        XCTAssertTrue(fuzzy.candidates.contains("自私") || fuzzy.commitPreview == "只是")
        let nasal = await type("lanren")
        XCTAssertTrue(nasal.candidates.contains("男人") && nasal.candidates.contains("懒人"))
    }

    func testConfigurationWaitsForEmptyComposition() async {
        let partial = await type("zisi")
        PinyinEngine.shared.configure(.init(learning: false, fuzzy: true, learningResetToken: savedToken))
        let unchanged = await action(.prepare)
        XCTAssertEqual(unchanged.candidates, partial.candidates)
        XCTAssertEqual(unchanged.input, "zisi")
        let next = await type("zisi")
        XCTAssertTrue(next.candidates.contains("只是"))
    }

    func testChineseTypingSettingsPersistAndClearOnlyOnConfirmation() throws {
        var stored = try JSONDecoder().decode(KeyboardPreferences.self, from: Data("{}".utf8))
        XCTAssertTrue(stored.pinyinLearningEnabled); XCTAssertFalse(stored.fuzzyPinyinEnabled)
        XCTAssertTrue(stored.pinyinGrammarEnabled)
        var clears = 0
        let page = TypingSettingsViewController(load: { stored }, save: { stored = $0 }, clearLearning: { clears += 1 })
        page.loadViewIfNeeded()
        XCTAssertEqual(page.tableView.numberOfSections, 2)
        XCTAssertEqual(page.tableView(page.tableView, numberOfRowsInSection: 1), 4)
        for row in 0...2 {
            let cell = page.tableView(page.tableView, cellForRowAt: .init(row: row, section: 1))
            let toggle = try XCTUnwrap(cell.accessoryView as? UISwitch)
            toggle.isOn.toggle(); toggle.sendActions(for: .valueChanged)
        }
        XCTAssertFalse(stored.pinyinLearningEnabled); XCTAssertTrue(stored.fuzzyPinyinEnabled)
        XCTAssertFalse(stored.pinyinGrammarEnabled)
        XCTAssertTrue(stored.autoCorrectionEnabled)
        XCTAssertEqual(try JSONDecoder().decode(KeyboardPreferences.self, from: JSONEncoder().encode(stored)), stored)
        let clear = page.tableView(page.tableView, cellForRowAt: .init(row: 3, section: 1))
        XCTAssertNil(clear.accessoryView)
        XCTAssertEqual(clear.accessibilityIdentifier, "typing.clear-learning")
        XCTAssertEqual(clears, 0)
    }
}
