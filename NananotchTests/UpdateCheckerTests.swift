import XCTest
@testable import Nananotch

final class UpdateCheckerTests: XCTestCase {
    func testVersionsAreReadFromTagsAndPlainNumbers() {
        XCTAssertEqual(AppVersion("0.1.0")?.parts, [0, 1, 0])
        XCTAssertEqual(AppVersion("v0.2.0")?.parts, [0, 2, 0])
        XCTAssertEqual(AppVersion(" V1.4 \n")?.parts, [1, 4])
        XCTAssertEqual(AppVersion("1.0.0-beta.2")?.parts, [1, 0, 0])
        XCTAssertEqual(AppVersion("12")?.parts, [12])
    }

    func testTextThatIsNotAVersionIsRefused() {
        for text in ["", "v", "latest", "0..1", "1.", ".1", "1.2.3.4.5", "-1.0", "99999999999999999999.0"] {
            XCTAssertNil(AppVersion(text), text)
        }
    }

    func testVersionsCompareNumberByNumber() throws {
        func version(_ text: String) throws -> AppVersion { try XCTUnwrap(AppVersion(text)) }
        XCTAssertLessThan(try version("0.1.0"), try version("0.2.0"))
        XCTAssertLessThan(try version("0.9.0"), try version("0.10.0"))
        XCTAssertLessThan(try version("0.1.9"), try version("0.2"))
        XCTAssertLessThan(try version("0.2"), try version("0.2.1"))
        XCTAssertGreaterThan(try version("1.0"), try version("0.99.99"))
        XCTAssertEqual(try version("0.2"), try version("v0.2.0"))
        XCTAssertFalse(try version("0.2") < version("0.2.0"))
    }

    func testANewerReleaseIsOfferedAndNothingElseIs() {
        XCTAssertEqual(UpdateChecker.state(latest: "v0.2.0", installed: "0.1.0"), .available("0.2.0"))
        XCTAssertEqual(UpdateChecker.state(latest: "v0.1.0", installed: "0.1.0"), .current)
        // A copy built ahead of the last release isn't told to go back to it.
        XCTAssertEqual(UpdateChecker.state(latest: "v0.1.0", installed: "0.2.0"), .current)
        XCTAssertNil(UpdateChecker.state(latest: "nightly", installed: "0.1.0"))
    }

    func testTheTagIsReadFromGitHubsAnswer() {
        let answer = Data(#"{"url":"https://api.github.com/repos/x/y/releases/1","tag_name":"v0.3.1","name":"Nananotch 0.3.1","draft":false,"assets":[]}"#.utf8)
        XCTAssertEqual(UpdateChecker.latestTag(in: answer), "v0.3.1")
    }

    func testAnAnswerWithoutAUsableTagIsNoAnswer() {
        let answers = [
            #"{"message":"Not Found","status":"404"}"#,
            #"{"tag_name":"latest"}"#,
            #"{"tag_name":42}"#,
            #"["v0.3.1"]"#,
            "<html>rate limited</html>",
            "",
        ]
        for answer in answers {
            XCTAssertNil(UpdateChecker.latestTag(in: Data(answer.utf8)), answer)
        }
    }

    func testTheAppLooksOnceADay() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(UpdateChecker.isDue(lastCheck: nil, now: now, automatic: true))
        XCTAssertFalse(UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-3600), now: now, automatic: true))
        XCTAssertFalse(UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-23.9 * 3600), now: now, automatic: true))
        XCTAssertTrue(UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-24 * 3600), now: now, automatic: true))
        // A last look dated in the future means the clock has been set back.
        XCTAssertTrue(UpdateChecker.isDue(lastCheck: now.addingTimeInterval(7 * 86400), now: now, automatic: true))
    }

    func testSwitchedOffItNeverLooksByItself() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(UpdateChecker.isDue(lastCheck: nil, now: now, automatic: false))
        XCTAssertFalse(UpdateChecker.isDue(lastCheck: now.addingTimeInterval(-30 * 86400), now: now, automatic: false))
    }
}
