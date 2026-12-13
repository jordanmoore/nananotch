import Foundation

/// Lists the sessions the Claude desktop app knows about, open or not, so
/// search can find them.
///
/// The app keeps one JSON record per session in its own support folder. Only
/// four things are taken from each: its id, title, folder and when it was last
/// used. Like the session registry, this isn't a documented interface, so
/// anything unreadable is skipped and a missing folder just means search
/// covers open sessions only.
final class DesktopSessionIndex {
    /// Called on the main queue with every session that isn't archived, most recently used first.
    var onChange: (([RecentSession]) -> Void)?

    private let root: URL
    private let queue = DispatchQueue(label: "nananotch.session-index", qos: .utility)
    private var cache: [String: Cached] = [:]
    private var lastPublished: [RecentSession]?

    private struct Cached {
        let modified: Date
        let size: Int
        let session: RecentSession?
    }

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Claude/claude-code-sessions", isDirectory: true)
    }

    /// Re-reads whatever has changed since the last look. Cheap when nothing has.
    func refresh() {
        queue.async { [self] in
            let sessions = scan()
            guard sessions != lastPublished else { return }
            lastPublished = sessions
            DispatchQueue.main.async { [weak self] in self?.onChange?(sessions) }
        }
    }

    private func scan() -> [RecentSession] {
        let files = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        var seen = Set<String>()
        var found: [RecentSession] = []

        // Records sit two folders down: one per account, then one per organisation.
        for account in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            for organisation in (try? files.contentsOfDirectory(at: account, includingPropertiesForKeys: nil)) ?? [] {
                let records = (try? files.contentsOfDirectory(at: organisation, includingPropertiesForKeys: keys)) ?? []
                for record in records where record.pathExtension == "json" && record.lastPathComponent.hasPrefix("local_") {
                    let values = try? record.resourceValues(forKeys: Set(keys))
                    guard let modified = values?.contentModificationDate, let size = values?.fileSize else { continue }
                    seen.insert(record.path)
                    if let cached = cache[record.path], cached.modified == modified, cached.size == size {
                        if let session = cached.session { found.append(session) }
                        continue
                    }
                    let session = (try? Data(contentsOf: record)).flatMap(Self.session(from:))
                    cache[record.path] = Cached(modified: modified, size: size, session: session)
                    if let session { found.append(session) }
                }
            }
        }
        for path in cache.keys where !seen.contains(path) { cache[path] = nil }
        return found.sorted { $0.lastActivity != $1.lastActivity ? $0.lastActivity > $1.lastActivity : $0.id < $1.id }
    }

    /// Reads one record. Nil for archived sessions and ones with no title yet.
    static func session(from data: Data) -> RecentSession? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["sessionId"] as? String, SessionLink.desktopURL(hostSessionID: id) != nil,
              let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              object["isArchived"] as? Bool != true else { return nil }
        let lastActivity = (object["lastActivityAt"] as? NSNumber) ?? (object["createdAt"] as? NSNumber)
        return RecentSession(
            id: id,
            title: title,
            directory: object["cwd"] as? String,
            lastActivity: Date(timeIntervalSince1970: (lastActivity?.doubleValue ?? 0) / 1000)
        )
    }
}
