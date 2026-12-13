import Foundation

/// A trace of what the keyboard handling saw, for working out problems that
/// only show up with real keys. Development builds only, and only when asked
/// for: NANANOTCH_KEY_TRACE has to be set, and NANANOTCH_DEBUG_DIR has to name a
/// folder to write it in. It records the code of each key pressed while the
/// list is open, which is enough to read back what was typed there, so it
/// stays off unless a problem needs it.
enum DebugLog {
    #if DEBUG
    private static let file: FileHandle? = {
        let environment = ProcessInfo.processInfo.environment
        guard environment["NANANOTCH_KEY_TRACE"] != nil, let folder = environment["NANANOTCH_DEBUG_DIR"] else { return nil }
        let url = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("events.log")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        return handle
    }()

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
    #endif

    static func note(_ message: @autoclosure () -> String) {
        #if DEBUG
        guard let file else { return }
        try? file.write(contentsOf: Data("\(clock.string(from: Date())) \(message())\n".utf8))
        #endif
    }
}
