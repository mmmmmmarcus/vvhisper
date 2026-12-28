import XCTest
@testable import vvhisper

final class PublicProfileTests: XCTestCase {
    func testPublicSerializationDropsUnknownCredentialAndHistoryFields() throws {
        let input = Data(#"{"schemaVersion":1,"dictionary":["vvhisper"],"snippets":[],"keyboard":{},"polish":true,"punctuation":true,"credentials":{"seedASR":"synthetic-secret"},"history":["private transcript"]}"#.utf8)
        let profile = try JSONDecoder().decode(PublicProfile.self, from: input)
        try profile.validate()
        let output = String(decoding: try JSONEncoder().encode(profile), as: UTF8.self)
        XCTAssertFalse(output.contains("synthetic-secret")); XCTAssertFalse(output.contains("private transcript"))
        XCTAssertFalse(output.contains("credentials")); XCTAssertFalse(output.contains("history"))
        XCTAssertEqual(profile.dictionary, ["vvhisper"])
    }
    func testModeMergesAsOneSelection() throws {
        let base = PublicProfile(polish: false)
        let fast = PublicProfile(polish: false, fastest: true)
        let polished = PublicProfile(polish: true)
        XCTAssertEqual(try PublicProfile.merge(base: base, local: base, remote: fast), fast)
        XCTAssertThrowsError(try PublicProfile.merge(base: base, local: polished, remote: fast))
        XCTAssertEqual(try JSONDecoder().decode(PublicProfile.self, from: JSONEncoder().encode(fast)), fast)
    }
    func testIndependentChangesMergeWithoutDeviceClockOrdering() throws {
        let base = PublicProfile()
        var local = base, remote = base
        local.dictionary = ["Local name"]; remote.punctuation = false
        let result = try PublicProfile.merge(base: base, local: local, remote: remote)
        XCTAssertEqual(result.dictionary, local.dictionary); XCTAssertFalse(result.punctuation)
    }
    func testDictionaryConflictsAreExplicitAndSnippetDeletionDoesNotResurrect() throws {
        let entry = Snippet(id: UUID(), revision: UUID(), abbreviation: "gmail", content: "synthetic@example.com")
        var base = PublicProfile(); base.snippets = [entry]
        var local = base, remote = base
        local.snippets = []; remote.polish = false
        let merged = try PublicProfile.merge(base: base, local: local, remote: remote)
        XCTAssertTrue(merged.snippets.isEmpty); XCTAssertFalse(merged.polish)
        remote.snippets = [Snippet(id: entry.id, revision: UUID(), abbreviation: "gmail", content: "updated@example.com")]
        XCTAssertThrowsError(try PublicProfile.merge(base: base, local: local, remote: remote))
        local = base; remote = base; local.dictionary = ["one"]; remote.dictionary = ["two"]
        XCTAssertThrowsError(try PublicProfile.merge(base: base, local: local, remote: remote))
    }
    func testConcurrentSnippetAdditionsMergeAndDuplicateAbbreviationsConflict() throws {
        let base = PublicProfile(); var local = base, remote = base
        local.snippets = [Snippet(id: UUID(), revision: UUID(), abbreviation: "one", content: "first")]
        remote.snippets = [Snippet(id: UUID(), revision: UUID(), abbreviation: "two", content: "second")]
        XCTAssertEqual(try PublicProfile.merge(base: base, local: local, remote: remote).snippets.count, 2)
        remote.snippets = [Snippet(id: UUID(), revision: UUID(), abbreviation: "ONE", content: "second")]
        XCTAssertThrowsError(try PublicProfile.merge(base: base, local: local, remote: remote))
    }
    func testInvalidOversizedAndDuplicateProfilesAreRejected() {
        var profile = PublicProfile(); profile.dictionary = [String(repeating: "x", count: 1025)]
        XCTAssertThrowsError(try profile.validate())
        let record = Snippet(id: UUID(), revision: UUID(), abbreviation: "one", content: "first")
        profile = PublicProfile(); profile.snippets = [record, record]; XCTAssertThrowsError(try profile.validate())
    }
}
