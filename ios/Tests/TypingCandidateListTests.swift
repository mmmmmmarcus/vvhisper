import XCTest
@testable import vvhisper

final class TypingCandidateListTests: XCTestCase {
    func testEnglishSlotsReserveFirstWordAndKeepOriginalActionAndID() {
        let list = TypingCandidateList()
        let emoji = ["😎", "🧊", "❄️"]
        let rows: [([String], [String], [String], [String])] = [
            ([], emoji, [], []),
            (["cool"], [], ["cool"], ["typing.0"]),
            (["cool"], emoji, ["cool", "😎", "🧊"], ["typing.0", "emoji.0", "emoji.1"]),
            (["cool", "cooler", "coolest"], [], ["cool", "cooler", "coolest"], ["typing.0", "typing.1", "typing.2"]),
            (["cool", "cooler", "coolest"], emoji, ["cool", "😎", "cooler"], ["typing.0", "emoji.0", "typing.1"])
        ]
        for (words, glyphs, texts, ids) in rows {
            list.replace(with: .english(words: words, emoji: glyphs), snapshot: .init())
            XCTAssertEqual(list.choices.map(\.text), texts)
            XCTAssertEqual(list.choices.map(\.identifier), ids.map { "candidate." + $0 })
            for candidate in list.choices {
                guard case let .english(text) = candidate.action else { return XCTFail("Unexpected selection route") }
                XCTAssertEqual(text, candidate.text)
            }
        }
        list.dismissWords(); XCTAssertTrue(list.choices.isEmpty)
    }

    func testChineseEmojiNeverRenumbersNativeIndicesOrChangesSpaceDefault() {
        let list = TypingCandidateList()
        let native = PinyinCandidates.Candidate(text: "看", identifier: "candidate.2", action: .choose(2))
        let word = PinyinCandidates.Candidate(text: "can", identifier: "candidate.english", action: .english("can"), addsSpaceOnSpaceKey: true)
        let rows: [([PinyinCandidates.Candidate], [String])] = [
            ([native, word], [native.identifier, "candidate.emoji.0", "candidate.emoji.1", word.identifier]),
            ([word, native], [word.identifier, "candidate.emoji.0", "candidate.emoji.1", native.identifier]),
            ([], ["candidate.emoji.0", "candidate.emoji.1"])
        ]
        for (choices, ids) in rows {
            list.replace(with: .pinyin(choices: choices, emoji: ["🥫", "👀"]), snapshot: .init())
            XCTAssertEqual(list.choices.map(\.identifier), ids)
            for item in list.choices {
                switch (item.identifier, item.action, item.spaceAction) {
                case (native.identifier, .choose(2), .choose(2)), (word.identifier, .english("can"), .english("can ")): break
                case ("candidate.emoji.0", .english("🥫"), .english("🥫")), ("candidate.emoji.1", .english("👀"), .english("👀")): break
                default: XCTFail("Changed selection or Space action for \(item.identifier)")
                }
            }
        }
    }

    private func snapshot() -> PinyinEngine.Snapshot {
        .init(input: "kan", candidates: ["看", "刊"], isLastPage: false, revision: 7, candidateOffset: 10)
    }

    func testPageAvailabilityUsesNativeInputAndLastPageFlag() {
        let list = TypingCandidateList()
        for (input, lastPage, available) in [("", true, false), ("", false, false), ("k", true, false), ("k", false, true)] {
            list.replace(with: .pinyin(choices: [], emoji: []), snapshot: .init(input: input, isLastPage: lastPage))
            XCTAssertEqual(list.hasMore, available)
            XCTAssertEqual(list.requestMore(revision: 7) != nil, available)
        }
    }

    func testBatchUsesReturnedAbsoluteIndicesAndStopsAtEmptyOrFinalPage() throws {
        let list = TypingCandidateList()
        let rows: [([String], Bool, Bool)] = [([], true, false), (["刊"], false, false), (["刊", "堪"], true, true)]
        for (texts, engineHasMore, expectedMore) in rows {
            list.replace(with: .pinyin(choices: [], emoji: ["👀"]), snapshot: snapshot())
            let request = try XCTUnwrap(list.requestMore(revision: 7))
            XCTAssertEqual(request.offset, 12) // Not the number of display slots.
            XCTAssertEqual(request.revision, 7)
            XCTAssertNil(list.requestMore(revision: 7))
            XCTAssertTrue(list.append(.init(offset: 15, texts: texts, hasMore: engineHasMore), for: request) { true })
            XCTAssertEqual(list.choices.map(\.text), ["👀"] + texts)
            for (i, choice) in list.choices.dropFirst().enumerated() {
                XCTAssertEqual(choice.identifier, "candidate.absolute.\(15 + i)")
                guard case let .chooseAbsolute(index) = choice.action else { return XCTFail("Wrong paging route") }
                XCTAssertEqual(index, 15 + i)
            }
            XCTAssertEqual(list.hasMore, expectedMore)
            XCTAssertEqual(list.requestMore(revision: 7)?.offset, expectedMore ? 15 + texts.count : nil)
        }
    }

    func testRerenderRejectsOldReplyWithoutUnlockingNewFetchEvenAtSameRevision() throws {
        let list = TypingCandidateList(), snapshot = snapshot()
        list.replace(with: .pinyin(choices: [], emoji: []), snapshot: snapshot)
        let stale = try XCTUnwrap(list.requestMore(revision: 7))
        list.replace(with: .pinyin(choices: [], emoji: ["👀"]), snapshot: snapshot)
        let current = try XCTUnwrap(list.requestMore(revision: 7))
        let batch = PinyinEngine.CandidateBatch(offset: 12, texts: ["刊"], hasMore: false)
        XCTAssertFalse(list.append(batch, for: stale) { XCTFail("Stale fetch should not inspect editor"); return true })
        XCTAssertNil(list.requestMore(revision: 7))
        XCTAssertEqual(list.choices.map(\.text), ["👀"])
        XCTAssertTrue(list.append(batch, for: current) { true })
        XCTAssertEqual(list.choices.map(\.text), ["👀", "刊"])
    }

    func testCurrentFetchCanRetryAfterNilReplyOrChangeOfDestination() throws {
        let list = TypingCandidateList()
        let batch = PinyinEngine.CandidateBatch(offset: 12, texts: ["刊"], hasMore: false)
        let rows: [(PinyinEngine.CandidateBatch?, Bool)] = [(nil, true), (batch, false)]
        for (reply, allowed) in rows {
            list.replace(with: .pinyin(choices: [], emoji: ["👀"]), snapshot: snapshot())
            let request = try XCTUnwrap(list.requestMore(revision: 7))
            XCTAssertFalse(list.append(reply, for: request) { allowed })
            XCTAssertEqual(list.choices.map(\.text), ["👀"])
            XCTAssertEqual(list.requestMore(revision: 7)?.offset, 12)
        }
    }
}
