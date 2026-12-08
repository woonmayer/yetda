import XCTest
@testable import YetdaCore

final class OCRLanguagesTests: XCTestCase {
    func test_cjk_languages_follow_the_persons_order_then_english() {
        XCTAssertEqual(OCRLanguages.cjkPass(preferred: ["ko-KR", "en-US", "ja-JP"]), ["ko-KR", "ja-JP", "en-US"])
        XCTAssertEqual(OCRLanguages.cjkPass(preferred: ["en-US", "zh-Hant-TW"]), ["zh-Hant", "en-US"])
        XCTAssertEqual(OCRLanguages.cjkPass(preferred: ["zh-Hans-CN", "zh-CN"]), ["zh-Hans", "en-US"])
        XCTAssertEqual(OCRLanguages.cjkPass(preferred: ["zh-HK"]), ["zh-Hant", "en-US"])
    }

    func test_no_extra_pass_without_a_cjk_language() {
        XCTAssertEqual(OCRLanguages.cjkPass(preferred: ["en-US", "de-DE", "ru-RU"]), [])
        XCTAssertEqual(OCRLanguages.cjkPass(preferred: []), [])
    }

    func test_cjk_detection() {
        XCTAssertTrue(OCRLanguages.containsCJK("비밀번호: sunshine"))
        XCTAssertTrue(OCRLanguages.containsCJK("パスワード：x"))
        XCTAssertTrue(OCRLanguages.containsCJK("密码: x"))
        XCTAssertFalse(OCRLanguages.containsCJK("пароль: sunshine"))
        XCTAssertFalse(OCRLanguages.containsCJK("H|ПWē: sunshine"))
    }
}
