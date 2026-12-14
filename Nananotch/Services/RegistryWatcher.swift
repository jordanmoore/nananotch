import Foundation

/// Reads the folder where Claude Code lists its running sessions, one small
/// JSON file per process.
///
/// The folder isn't a documented interface, so everything here is defensive:
/// unknown fields are ignored, anything unreadable is skipped, and when the
/// folder is missing the app carries on with hooks alone.
final class RegistryWatcher {
    /// Called on the main queue with the live sessions, or nil when there is no registry.
    var onChange: (([RegistryEntry]?) -> Void)?

    private let directory: URL
    private let recordFolders: () -> [URL]?
    private let queue = DispatchQueue(label: "nananotch.registry", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var lastListing: [RegistryEntry]??

    /// - Parameter recordFolders: where the Claude desktop app keeps a record
    ///   of each of its sessions, to tell a spare one from one in use.
    init(directory: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/sessions"),
         recordFolders: @escaping () -> [URL]? = { DesktopSessionIndex.recordFolders() }) {
        self.directory = directory
        self.recordFolders = recordFolders
    }

    func start(interval: TimeInterval = 1.5) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.poll() }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func poll() {
        let listing = Self.read(directory, recordFolders: recordFolders())
        guard lastListing.map({ $0 != listing }) ?? true else { return }
        lastListing = listing
        DispatchQueue.main.async { [weak self] in self?.onChange?(listing) }
    }

    /// - Parameter recordFolders: the Claude desktop app's record folders, or
    ///   nil when they can't be looked in, in which case no session is taken
    ///   for a spare.
    static func read(_ directory: URL, recordFolders: [URL]? = nil) -> [RegistryEntry]? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return nil
        }
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? Data(contentsOf: $0) }
            .compactMap(entry(from:))
            .filter { ProcessTree.isAlive($0.pid) }
            .map { entry in
                guard let recordFolders, let host = entry.hostSessionID else { return entry }
                var entry = entry
                entry.isSpare = !DesktopSessionIndex.hasRecord(for: host, in: recordFolders)
                return entry
            }
            .sorted { $0.sessionID < $1.sessionID }
    }

    static func entry(from data: Data) -> RegistryEntry? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessionID = object["sessionId"] as? String, !sessionID.isEmpty,
              let pid = (object["pid"] as? NSNumber)?.int32Value, pid > 0 else { return nil }
        // Only sessions a person is driving. Headless runs come and go on their own.
        if let kind = object["kind"] as? String, kind != "interactive" { return nil }
        let statusDate = (object["statusUpdatedAt"] as? NSNumber).map {
            Date(timeIntervalSince1970: $0.doubleValue / 1000)
        }
        return RegistryEntry(
            sessionID: sessionID,
            pid: pid,
            directory: object["cwd"] as? String,
            name: object["name"] as? String,
            status: object["status"] as? String,
            statusUpdatedAt: statusDate,
            hostSessionID: object["hostSessionId"] as? String
        )
    }
}
