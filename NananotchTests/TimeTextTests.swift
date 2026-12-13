import AppKit
import QuartzCore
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

    func testTheWaveMovesInEqualStepsThatJoinUp() {
        let offsets = LayerGlyph.driftOffsets(period: 12, cycle: 1.8, stepsPerSecond: 20)
        XCTAssertEqual(offsets.count, 36)
        XCTAssertEqual(offsets.first, 0)
        for (later, earlier) in zip(offsets.dropFirst(), offsets) {
            XCTAssertEqual(later - earlier, 12.0 / 36, accuracy: 0.0001)
        }
        // One more step from the last is a whole period on: where it began.
        XCTAssertEqual((offsets.last ?? 0) + 12.0 / 36, 12, accuracy: 0.0001)
    }

    func testTheWaveStepsAreSmallAndFallOnWholeFrames() {
        let rate = WorkingWave.stepsPerSecond
        let steps = WorkingWave.cycle * rate
        XCTAssertEqual(steps, steps.rounded(), accuracy: 0.0001)
        // Under half a point is under a pixel on a Retina display.
        XCTAssertLessThan(WorkingWave.period / steps, 0.5)
        XCTAssertEqual((60 / rate).rounded(), 60 / rate, accuracy: 0.0001)
        XCTAssertEqual((120 / rate).rounded(), 120 / rate, accuracy: 0.0001)
    }

    func testTheWaveIsSteppedUnlessToldToMoveOnEveryFrame() throws {
        let stepped = try XCTUnwrap(LayerGlyph.drift(period: 12, cycle: 1.8, stepsPerSecond: 20) as? CAKeyframeAnimation)
        XCTAssertEqual(stepped.calculationMode, .discrete)
        XCTAssertEqual(stepped.values?.count, 36)
        XCTAssertEqual(stepped.keyTimes?.count, 37)
        XCTAssertEqual(stepped.keyTimes?.first, 0)
        XCTAssertEqual(stepped.keyTimes?.last, 1)
        XCTAssertEqual(stepped.duration, 1.8)
        XCTAssertEqual(stepped.repeatCount, .infinity)

        let smooth = LayerGlyph.drift(period: 12, cycle: 1.8, stepsPerSecond: 0)
        XCTAssertTrue(smooth is CABasicAnimation)
    }

    @MainActor
    func testTheWaveTheAppDrawsIsTheSteppedOne() throws {
        let view = LayerGlyph.GlyphView(kind: .wave)
        view.frame = NSRect(x: 0, y: 0, width: 14, height: 10)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView?.addSubview(view)
        view.layoutSubtreeIfNeeded()

        let wave = try XCTUnwrap(view.layer?.sublayers?.first as? CAShapeLayer)
        XCTAssertNotNil(view.layer?.mask)
        // With Reduce Motion on, the wave stands still.
        guard !Motion.isReduced else { return XCTAssertNil(wave.animation(forKey: "drift")) }
        let drift = try XCTUnwrap(wave.animation(forKey: "drift") as? CAKeyframeAnimation)
        XCTAssertEqual(drift.calculationMode, .discrete)
        XCTAssertEqual(drift.values?.count, Int((WorkingWave.cycle * WorkingWave.stepsPerSecond).rounded()))
        XCTAssertEqual(drift.duration, WorkingWave.cycle)
        // Begun on the clock: at the start of the cycle now under way.
        let sinceBegan = wave.convertTime(CACurrentMediaTime(), from: nil) - drift.beginTime
        XCTAssertGreaterThanOrEqual(sinceBegan, 0)
        XCTAssertLessThan(sinceBegan, WorkingWave.cycle + 0.5)
    }
}
