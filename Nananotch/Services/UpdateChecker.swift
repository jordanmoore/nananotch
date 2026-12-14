import Foundation

/// A version number such as 0.2.0, as the app carries it and as a release is tagged.
struct AppVersion: Comparable, CustomStringConvertible {
    let parts: [Int]

    /// Reads "0.2.0", "v0.2.0" or "0.2". Anything after the numbers, such as
    /// "-beta", is left off. Nil for text that doesn't start with a number.
    init?(_ text: String) {
        var trimmed = Substring(text.trimmingCharacters(in: .whitespacesAndNewlines))
        if trimmed.first == "v" || trimmed.first == "V" { trimmed = trimmed.dropFirst() }
        let numbers = trimmed.prefix { ("0"..."9").contains($0) || $0 == "." }
        let pieces = numbers.split(separator: ".", omittingEmptySubsequences: false)
        guard !pieces.isEmpty, pieces.count <= 4 else { return nil }
        var parts: [Int] = []
        for piece in pieces {
            guard let number = Int(piece) else { return nil }
            parts.append(number)
        }
        self.parts = parts
    }

    private func part(_ index: Int) -> Int { index < parts.count ? parts[index] : 0 }

    // 0.2 and 0.2.0 are the same version.
    static func == (a: AppVersion, b: AppVersion) -> Bool {
        (0..<max(a.parts.count, b.parts.count)).allSatisfy { a.part($0) == b.part($0) }
    }

    static func < (a: AppVersion, b: AppVersion) -> Bool {
        for index in 0..<max(a.parts.count, b.parts.count) where a.part(index) != b.part(index) {
            return a.part(index) < b.part(index)
        }
        return false
    }

    var description: String { parts.map(String.init).joined(separator: ".") }
}

/// What's known about a newer version.
enum UpdateState: Equatable {
    /// Nothing has been asked yet.
    case unchecked
    case checking
    /// The version running is the latest.
    case current
    /// A newer version is out: its number, without the "v".
    case available(String)
    /// The last check asked for by hand got no answer.
    case failed
}

/// A release as GitHub describes it.
struct Release: Equatable {
    /// Its tag, such as "v0.2.0".
    let tag: String
    /// The SHA-256 GitHub gives for the zip attached to it, in lowercase hex.
    /// Nil when it gives none.
    let digest: String?
}

/// Finds out whether a newer version has been released. It asks GitHub for
/// the latest release of the app's own repository and reads the version from
/// its tag. The request carries the app's name and version and nothing else.
/// Apart from downloading a release when you ask it to update, that is all
/// the app ever sends anywhere.
enum UpdateChecker {
    /// Where the latest release is offered for download. Opened in the browser.
    static let releasePage = URL(string: "https://github.com/jordanmoore/nananotch/releases/latest")!
    private static let endpoint = URL(string: "https://api.github.com/repos/jordanmoore/nananotch/releases/latest")!

    /// The name the app's zip has on every release.
    static let archiveName = "Nananotch.zip"

    #if DEBUG
    /// A folder to take releases from instead of GitHub, for trying an update
    /// without publishing one: it holds `latest.json`, in the shape of
    /// GitHub's answer, and the zip.
    static var standIn: URL? {
        ProcessInfo.processInfo.environment["NANANOTCH_UPDATE_SOURCE"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }
    #endif

    /// How often the app looks by itself.
    static let interval: TimeInterval = 24 * 60 * 60

    static var installed: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// The latest release in GitHub's answer. Nil when the answer has no tag
    /// that reads as a version.
    static func latestRelease(in data: Data) -> Release? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String, AppVersion(tag) != nil else { return nil }
        let assets = object["assets"] as? [[String: Any]] ?? []
        let archive = assets.first { $0["name"] as? String == archiveName }
        return Release(tag: tag, digest: (archive?["digest"] as? String).flatMap(sha256))
    }

    /// The tag of the latest release in GitHub's answer.
    static func latestTag(in data: Data) -> String? {
        latestRelease(in: data)?.tag
    }

    /// The hex of a digest written as GitHub writes it, "sha256:" and 64
    /// hex digits. Nil for anything else.
    static func sha256(_ digest: String) -> String? {
        let prefix = "sha256:"
        guard digest.hasPrefix(prefix) else { return nil }
        let hex = digest.dropFirst(prefix.count).lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }

    /// What a release's tag means for the version that's running. Nil when
    /// either can't be read as a version.
    static func state(latest tag: String, installed: String) -> UpdateState? {
        guard let latest = AppVersion(tag), let running = AppVersion(installed) else { return nil }
        return latest > running ? .available(latest.description) : .current
    }

    /// Whether it's time for the app to look by itself.
    static func isDue(lastCheck: Date?, now: Date, automatic: Bool) -> Bool {
        guard automatic else { return false }
        guard let lastCheck else { return true }
        // A clock that has been set back shouldn't put the next look off for ever.
        return now.timeIntervalSince(lastCheck) >= interval || lastCheck > now
    }

    /// Asks GitHub. Nil when there's no answer, or none that makes sense.
    static func fetchLatest() async -> Release? {
        #if DEBUG
        if let standIn {
            return (try? Data(contentsOf: standIn.appendingPathComponent("latest.json"))).flatMap(latestRelease)
        }
        #endif
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Nananotch/\(installed)", forHTTPHeaderField: "User-Agent")
        // Nothing is kept between requests: no cookies, no cache.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return latestRelease(in: data)
    }

    static func fetchLatestTag() async -> String? {
        await fetchLatest()?.tag
    }
}
