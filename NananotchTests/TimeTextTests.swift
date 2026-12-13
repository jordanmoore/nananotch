import XCTest
@testable import Nananotch

final class TimeTextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testTimeWording() {
        XCTAssertEqual(TimeText.span(20), "1m")
        XCTAssertEqual(TimeText.span(42 * 60), "42m")
        XCTAssertEqual(TimeText.span(3 * 3600 + 12 * 60), "3h 12m")
        XCTAssertEqual(TimeText.span(14 * 3600), "14h")
        XCTAssertEqual(TimeText.span(4 * 86400 + 2 * 3600), "4d 2h")
        XCTAssertEqual(TimeText.ago(now.addingTimeInterval(-30), now: now), "just now")
        XCTAssertEqual(TimeText.ago(now.addingTimeInterval(-300), now: now), "5m ago")
        XCTAssertEqual(TimeText.ago(now.addingTimeInterval(-3 * 86400), now: now), "3d ago")
        XCTAssertEqual(TimeText.clock(7), "0:07")
        XCTAssertEqual(TimeText.clock(84), "1:24")
        XCTAssertEqual(TimeText.clock(3735), "1:02:15")
        XCTAssertEqual(TimeText.compactClock(84), "1:24")
        XCTAssertEqual(TimeText.compactClock(30 * 60 + 25), "30m")
        XCTAssertEqual(TimeText.compactClock(3735), "1h 2m")
        XCTAssertEqual(TimeText.compactClock(11 * 3600), "11h")
    }

    func testTheRowPairing() {
        // The title is set like the clock beside the notch, 12 medium, over
        // a detail line at 11 regular.
        XCTAssertEqual(Typo.rowTitleSize, 12)
        XCTAssertEqual(Typo.rowDetailSize, 11)
        XCTAssertEqual(Typo.rowTitleWeight, 500)
        XCTAssertEqual(Typo.rowDetailWeight, 400)
    }

    func testTheClosedIndicatorOnlyTakesTheRoomItNeeds() {
        XCTAssertEqual(Layout.earWidth(for: .quiet), 0)
        // Unread shows its mark alone; working adds a clock.
        XCTAssertLessThan(Layout.earWidth(for: .unread), Layout.earWidth(for: .working(since: now, label: "Thinking")))
        XCTAssertEqual(Layout.earWidth(for: .decision), Layout.earWidth(for: .unread))
    }
}
