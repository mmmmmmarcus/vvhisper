import XCTest
import AppKit
@testable import vvhisper

final class DictationNoticeTests: XCTestCase {
    func testActionableFailuresAndProviderTextPrivacy() {
        let cases = [
            ("Accessibility permission is missing", "DICT-ACCESS"),
            ("Microphone access is off for vvhisper", "DICT-MIC-PERMISSION"),
            ("No audio arrived from the Mac's microphone.", "DICT-AUDIO"),
            ("Seed ASR did not answer (error 401: secret-private-response).", "DICT-CREDENTIALS"),
            ("HTTP 429 quota exceeded", "DICT-SERVICE-LIMIT"),
            ("focus moved to another field", "DICT-INSERT"),
            ("Server returned secret-private-response", "DICT-RECOGNITION"),
        ]
        for (detail, code) in cases {
            let notice = DictationNotice.failure(detail)
            XCTAssertEqual(notice.code, code)
            XCTAssertFalse(notice.message.contains("secret-private-response"))
        }
        XCTAssertTrue(DictationNotice.failure("Accessibility permission is missing").accessibilityPermission)
        XCTAssertFalse(DictationNotice.failure("No audio").accessibilityPermission)
        XCTAssertEqual(DictationNotice.polishing.code, "DICT-POLISH")
    }

    func testCompactSystemPayloadHasNoDiagnosticsOrSound() {
        let notices = [DictationNotice.failure("accessibility"), .failure("microphone access"),
            .failure("no audio"), .failure("401 private"), .failure("429"), .failure("focus"),
            .failure("private provider body"), .noSpeech, .polishing, .helper, .audioSetup]
        for notice in notices {
            let content = notice.notificationContent
            XCTAssertLessThanOrEqual(content.title.count, 30)
            XCTAssertLessThanOrEqual(content.body.count, 65)
            XCTAssertFalse(content.body.contains(notice.code))
            XCTAssertNil(content.sound)
            XCTAssertEqual(content.threadIdentifier, "vvhisper.errors")
        }
        XCTAssertEqual(DictationNotice.failure("microphone access").notificationContent.userInfo["microphonePermission"] as? Bool, true)
    }

    func testRepeatedFailuresAreThrottledButOtherErrorsRemainVisible() {
        var throttle = DictationNoticeThrottle()
        XCTAssertTrue(throttle.accept("DICT-AUDIO", at: 100))
        XCTAssertFalse(throttle.accept("DICT-AUDIO", at: 101))
        XCTAssertTrue(throttle.accept("DICT-POLISH", at: 102))
        XCTAssertFalse(throttle.accept("DICT-AUDIO", at: 129))
        XCTAssertTrue(throttle.accept("DICT-AUDIO", at: 130))
    }
}
