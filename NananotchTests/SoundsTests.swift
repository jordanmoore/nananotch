import AVFAudio
import XCTest
@testable import Nananotch

final class SoundsTests: XCTestCase {
    func testEveryRecordingIsInTheAppAndPlayable() throws {
        XCTAssertEqual(Sounds.fileNames.count, 8)
        for name in Sounds.fileNames {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "caf"), name)
            let player = try AVAudioPlayer(contentsOf: url)
            XCTAssertEqual(player.format.sampleRate, 48000, name)
            XCTAssertEqual(player.numberOfChannels, 2, name)
            // A tick is under a quarter of a second; the other two under half.
            XCTAssertGreaterThan(player.duration, 0.1, name)
            XCTAssertLessThan(player.duration, name.hasPrefix("select") ? 0.25 : 0.5, name)
            XCTAssertTrue(player.prepareToPlay(), name)
        }
    }

    func testTheLicenceForTheSoundsShipsWithThem() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Cuelume-LICENSE", withExtension: "txt"))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("MIT License"))
        XCTAssertTrue(text.contains("Daniel Belyi"))
    }

    func testASessionNewlyWaitingSoundsAttention() {
        XCTAssertEqual(Sounds.cue(waiting: ["a"], wasWaiting: [], unread: [], wasUnread: []), .attention)
        XCTAssertEqual(Sounds.cue(waiting: ["a", "b"], wasWaiting: ["a"], unread: [], wasUnread: []), .attention)
    }

    func testATurnNewlyFinishedSoundsReady() {
        XCTAssertEqual(Sounds.cue(waiting: [], wasWaiting: [], unread: ["a"], wasUnread: []), .ready)
        XCTAssertEqual(Sounds.cue(waiting: [], wasWaiting: [], unread: ["a", "b"], wasUnread: ["b"]), .ready)
        // The session that was waiting has been answered and finished.
        XCTAssertEqual(Sounds.cue(waiting: [], wasWaiting: ["a"], unread: ["a"], wasUnread: []), .ready)
    }

    func testADecisionComesBeforeAFinishedTurn() {
        XCTAssertEqual(Sounds.cue(waiting: ["a"], wasWaiting: [], unread: ["b"], wasUnread: []), .attention)
    }

    func testNothingNewIsSilent() {
        XCTAssertNil(Sounds.cue(waiting: [], wasWaiting: [], unread: [], wasUnread: []))
        XCTAssertNil(Sounds.cue(waiting: ["a"], wasWaiting: ["a"], unread: ["b"], wasUnread: ["b"]))
        // Answered, read, or closed: things leaving make no sound.
        XCTAssertNil(Sounds.cue(waiting: [], wasWaiting: ["a"], unread: [], wasUnread: ["b"]))
        XCTAssertNil(Sounds.cue(waiting: ["a"], wasWaiting: ["a", "c"], unread: [], wasUnread: ["b"]))
    }

    func testQuickRepeatsAreLightened() {
        XCTAssertEqual(Sounds.cadenceLevel(sinceLast: 5), 1)
        XCTAssertEqual(Sounds.cadenceLevel(sinceLast: 0.220), 1)
        XCTAssertEqual(Sounds.cadenceLevel(sinceLast: 0.145), 0.89, accuracy: 0.001)
        XCTAssertEqual(Sounds.cadenceLevel(sinceLast: 0.070), 0.78, accuracy: 0.001)
        XCTAssertEqual(Sounds.cadenceLevel(sinceLast: 0.010), 0.78, accuracy: 0.001)
        XCTAssertEqual(Sounds.cadenceLevel(sinceLast: -1), 0.78, accuracy: 0.001)
    }

    func testNoRecordingPlaysTwiceRunning() {
        for last in 0..<Sounds.selectTakes {
            for roll in 0..<12 {
                let next = Sounds.nextTake(after: last, roll: roll)
                XCTAssertNotEqual(next, last)
                XCTAssertTrue((0..<Sounds.selectTakes).contains(next))
            }
        }
        XCTAssertEqual(Set((0..<12).map { Sounds.nextTake(after: nil, roll: $0) }), [0, 1, 2])
        XCTAssertEqual(Set((0..<12).map { Sounds.nextTake(after: 0, roll: $0) }), [1, 2])
    }
}
