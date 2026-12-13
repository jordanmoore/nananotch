import AVFAudio
import Foundation

/// The panel's three sounds: a drip as the pick moves through the list, a
/// drop into water when a turn finishes, and a note bent up like a question
/// when a session stops for a decision.
///
/// They are the "select", "ready" and "attention" cues of Cuelume's Bubble
/// set (cuelume.dev, by Daniel Belyi, MIT; its licence ships in the app).
/// Cuelume makes its sounds in the browser as they play, so here they are
/// recordings of its own output: each cue rendered once at 48 kHz and kept
/// as a small lossless file.
final class Sounds {
    enum Cue: Equatable {
        /// The pick moved. Cuelume plays a later option a little higher and
        /// an earlier one a little lower, so the two directions are separate
        /// recordings.
        case select(forward: Bool)
        /// A turn has finished and not been looked at: the banana's sound.
        case ready
        /// A session has stopped until something is decided.
        case attention
    }

    /// Cuelume never plays "select" the same way twice: its pitch moves by a
    /// few percent each time. Three recordings of each direction stand in for
    /// that, and no recording is played twice running.
    static let selectTakes = 3

    /// Every recording the app carries, by file name.
    static let fileNames: [String] = ["ready", "attention"]
        + ["down", "up"].flatMap { direction in (1...selectTakes).map { "select-\(direction)-\($0)" } }

    /// What a change in the sessions should sound like, if anything. A
    /// session newly waiting on a decision comes first, as its mark does
    /// beside the notch; otherwise a turn newly finished and unread.
    static func cue(waiting: Set<String>, wasWaiting: Set<String>, unread: Set<String>, wasUnread: Set<String>) -> Cue? {
        if !waiting.isSubset(of: wasWaiting) { return .attention }
        if !unread.isSubset(of: wasUnread) { return .ready }
        return nil
    }

    /// How loud a "select" is, given how long ago the last one was. Cuelume
    /// lightens a cue that repeats quickly: by nothing when plays are more
    /// than 220 ms apart, and by 22% when they are 70 ms apart or closer.
    static func cadenceLevel(sinceLast seconds: TimeInterval) -> Float {
        let speed = min(1, max(0, (0.220 - seconds) / (0.220 - 0.070)))
        return Float(1 - 0.22 * speed)
    }

    /// The next recording to use: any but the one just played.
    static func nextTake(after last: Int?, roll: Int) -> Int {
        guard let last else { return roll % selectTakes }
        return (last + 1 + roll % (selectTakes - 1)) % selectTakes
    }

    // Loading a file and starting the audio hardware can each take a moment,
    // so all of it happens off the main thread: a key press never waits on a
    // sound.
    private let queue = DispatchQueue(label: "uk.co.jordanm.Nananotch.sounds", qos: .userInteractive)
    private var players: [String: AVAudioPlayer] = [:]
    private var lastTake: [Bool: Int] = [:]
    private var lastSelect: TimeInterval = 0

    func play(_ cue: Cue) {
        let now = ProcessInfo.processInfo.systemUptime
        queue.async { [self] in
            switch cue {
            case .ready:
                start("ready", volume: 1)
            case .attention:
                start("attention", volume: 1)
            case .select(let forward):
                let take = Self.nextTake(after: lastTake[forward], roll: Int.random(in: 0..<Self.selectTakes))
                lastTake[forward] = take
                // Cuelume also moves each play's level by a tenth either way.
                // A player can't go above full volume, so the same spread sits
                // just under it.
                let level = Self.cadenceLevel(sinceLast: now - lastSelect) * Float.random(in: 0.82...1)
                lastSelect = now
                start("select-\(forward ? "down" : "up")-\(take + 1)", volume: level)
            }
        }
    }

    /// Reads the "select" recordings ahead of the first key press, so the
    /// first step through the list sounds as promptly as the rest.
    func prepareSelect() {
        queue.async { [self] in
            for name in Self.fileNames where name.hasPrefix("select") { player(name)?.prepareToPlay() }
        }
    }

    private func start(_ name: String, volume: Float) {
        guard let player = player(name) else { return }
        // Played again before it has rung out, it starts over.
        player.currentTime = 0
        player.volume = volume
        player.play()
    }

    private func player(_ name: String) -> AVAudioPlayer? {
        if let player = players[name] { return player }
        guard let url = Bundle.main.url(forResource: name, withExtension: "caf"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        players[name] = player
        return player
    }
}
