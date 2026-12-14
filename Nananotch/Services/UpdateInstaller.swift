import AppKit
import CryptoKit
import Security

/// Why an update didn't go in. In every case the copy that was running is
/// the copy that's left.
enum UpdateFailure: Error, Equatable {
    /// GitHub didn't answer, or the download didn't arrive whole.
    case download
    /// What arrived isn't the release it should be.
    case rejected
    /// The copy that's running couldn't be swapped for the new one.
    case replace
    /// The new version wouldn't start, so the one running was put back.
    case launch
}

/// Where an update has got to. The version is the one on its way.
enum UpdateInstall: Equatable {
    case idle
    case downloading(String)
    case installing(String)
    case failed(UpdateFailure)

    var isUnderWay: Bool {
        switch self {
        case .downloading, .installing: return true
        case .idle, .failed: return false
        }
    }
}

/// Whether the app can be swapped for a newer copy where it sits.
enum Placement: Equatable {
    case replaceable
    /// It's running from somewhere that can't be written to: the read-only
    /// copy macOS runs a download from until it has been moved, or a disk
    /// image. Moved to the Applications folder, it can update itself.
    case temporary
    /// Its folder belongs to someone else.
    case locked
}

/// Puts a newer release in the place of the copy that's running: downloads
/// the release's zip from GitHub, checks it, unpacks it, swaps the two apps
/// and starts the new one.
///
/// The zip is fetched over HTTPS from the app's own releases and nowhere
/// else, and where it came from is not what it's trusted for. It has to be
/// signed with the key releases are signed with, whose public half the app
/// carries. It also has to match the checksum GitHub gives for it, hold
/// this app and no other, carry the version that was asked for, and have a
/// code signature that holds together. A release signed by a developer team
/// is held to that team as well.
enum UpdateInstaller {
    /// The public half of the key releases are signed with. The private half
    /// is in the keychain of whoever makes them and nowhere else, so nobody
    /// who can only change what GitHub serves can make an update the app
    /// will take. `scripts/update-key.swift` makes the key and signs with it.
    static let signingKey = "oC8cPAwpapowpJXkA4MsOGjMAxTRhyJ4sCZYhUrxuGc="

    /// The key an update is held to.
    static var trustedKey: String {
        #if DEBUG
        // Releases taken from a folder are signed with a key made for the trial.
        if UpdateChecker.standIn != nil, let key = ProcessInfo.processInfo.environment["NANANOTCH_UPDATE_KEY"] { return key }
        #endif
        return signingKey
    }

    /// More than any release should weigh. A download past this is dropped.
    static let sizeLimit = 50 * 1024 * 1024

    /// Passed to the new copy with the old one's process id, so that it
    /// waits for the old one to go instead of stepping aside for it.
    static let afterUpdateFlag = "--after-update"

    // MARK: Where things are

    /// Where a release's zip is downloaded from. Built from the tag, not
    /// taken from GitHub's answer, so it can only ever point at this
    /// repository's releases.
    static func archiveURL(tag: String) -> URL? {
        guard tag.range(of: #"^v?[0-9]+(\.[0-9]+){0,3}$"#, options: .regularExpression) != nil else { return nil }
        #if DEBUG
        if let standIn = UpdateChecker.standIn { return standIn.appendingPathComponent(UpdateChecker.archiveName) }
        #endif
        return URL(string: "https://github.com/jordanmoore/nananotch/releases/download/\(tag)/\(UpdateChecker.archiveName)")
    }

    /// Where the zip's signature is: beside it, under the same name with
    /// ".sig" added.
    static func signatureURL(tag: String) -> URL? {
        archiveURL(tag: tag).map { $0.deletingLastPathComponent().appendingPathComponent($0.lastPathComponent + ".sig") }
    }

    /// Whether a redirect met on the way to the zip may be followed. GitHub
    /// hands downloads on to its own file servers.
    static func mayFollow(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    static func placement(of app: URL,
                          isWritable: (String) -> Bool = { FileManager.default.isWritableFile(atPath: $0) }) -> Placement {
        if app.path.contains("/AppTranslocation/") { return .temporary }
        if (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true { return .temporary }
        return isWritable(app.deletingLastPathComponent().path) && isWritable(app.path) ? .replaceable : .locked
    }

    /// The process the new copy was told to wait for, if it was told.
    static func predecessor(in arguments: [String]) -> pid_t? {
        guard let flag = arguments.firstIndex(of: afterUpdateFlag), arguments.count > flag + 1,
              let pid = pid_t(arguments[flag + 1]), pid > 1 else { return nil }
        return pid
    }

    // MARK: Fetching and checking

    /// A release unpacked and checked, waiting beside the app it replaces.
    struct Staged {
        /// A folder of its own on the same volume as the app, so that the
        /// swap is a rename and not a copy.
        let folder: URL
        let app: URL

        func discard() {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Downloads a release, checks it and unpacks it ready to swap in.
    /// - Parameters:
    ///   - app: the copy it will replace.
    ///   - identifier: the bundle identifier it must have.
    ///   - installed: the version it must be newer than.
    ///   - team: the developer team it must be signed by, if the copy
    ///     that's running is signed by one.
    ///   - key: the public half of the key its zip must be signed with.
    static func stage(_ release: Release, for app: URL, identifier: String, installed: String,
                      team: String?, key: String = trustedKey) async throws -> Staged {
        guard let source = archiveURL(tag: release.tag), let beside = signatureURL(tag: release.tag) else {
            throw UpdateFailure.rejected
        }
        let archive = try await download(source, limit: sizeLimit, ifMissing: .download)
        if let digest = release.digest, sha256(of: archive) != digest { throw UpdateFailure.rejected }
        // A release with no signature beside it isn't one to install.
        let signature = try await download(beside, limit: 1024, ifMissing: .rejected)
        guard isSigned(archive, by: signature, key: key) else { throw UpdateFailure.rejected }

        let files = FileManager.default
        guard let folder = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                          appropriateFor: app, create: true) else { throw UpdateFailure.replace }
        let staged = Staged(folder: folder, app: folder.appendingPathComponent("unpacked/Nananotch.app", isDirectory: true))
        do {
            let zip = folder.appendingPathComponent(UpdateChecker.archiveName)
            do { try archive.write(to: zip) } catch { throw UpdateFailure.replace }
            guard unpack(zip, into: folder.appendingPathComponent("unpacked", isDirectory: true)) else { throw UpdateFailure.rejected }
            try check(staged.app, is: release.tag, identifier: identifier, newerThan: installed, team: team)
            return staged
        } catch {
            staged.discard()
            throw error
        }
    }

    /// Fetches a file from a release.
    /// - Parameters:
    ///   - limit: the most it may weigh. Past that it's dropped.
    ///   - missing: what it means for the release not to have the file.
    static func download(_ source: URL, limit: Int, ifMissing missing: UpdateFailure) async throws -> Data {
        #if DEBUG
        if source.isFileURL {
            guard FileManager.default.fileExists(atPath: source.path) else { throw missing }
            guard let data = try? Data(contentsOf: source), data.count <= limit else { throw UpdateFailure.download }
            return data
        }
        #endif
        var request = URLRequest(url: source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Nananotch/\(UpdateChecker.installed)", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard())
            let status = (response as? HTTPURLResponse)?.statusCode
            if status == 404 { throw missing }
            guard status == 200, response.expectedContentLength <= Int64(limit) else { throw UpdateFailure.download }
            var data = Data()
            data.reserveCapacity(max(0, Int(response.expectedContentLength)))
            for try await byte in bytes {
                data.append(byte)
                if data.count > limit { throw UpdateFailure.download }
            }
            return data
        } catch let failure as UpdateFailure {
            throw failure
        } catch {
            throw UpdateFailure.download
        }
    }

    /// Whether a zip was signed with the private half of a key, given the
    /// signature as it's published, in base64, and the key's public half.
    static func isSigned(_ archive: Data, by signature: Data, key: String) -> Bool {
        guard let half = Data(base64Encoded: key), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: half),
              let text = String(data: signature, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let signed = Data(base64Encoded: text), signed.count == 64 else { return false }
        return key.isValidSignature(signed, for: archive)
    }

    static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Unpacks a zip the way the Finder would, keeping what's inside an app
    /// as it was: links, permissions and the rest.
    static func unpack(_ zip: URL, into folder: URL) -> Bool {
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, folder.path]
        ditto.standardOutput = FileHandle.nullDevice
        ditto.standardError = FileHandle.nullDevice
        do { try ditto.run() } catch { return false }
        ditto.waitUntilExit()
        return ditto.terminationStatus == 0
    }

    /// Holds an unpacked app to what was asked for: this app, at the
    /// release's version, newer than the one running, with a signature that
    /// covers everything in it.
    static func check(_ app: URL, is tag: String, identifier: String, newerThan installed: String,
                      team: String?) throws {
        let isFolder = (try? app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]))
            .map { $0.isDirectory == true && $0.isSymbolicLink != true } ?? false
        guard isFolder,
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier,
              let version = (info["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init),
              let wanted = AppVersion(tag), version == wanted,
              let running = AppVersion(installed), version > running,
              signatureHolds(for: app, identifier: identifier, team: team) else { throw UpdateFailure.rejected }
    }

    static func signatureHolds(for app: URL, identifier: String, team: String?) -> Bool {
        // Both go into a requirement's text, so neither may hold anything
        // that could end the text early.
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-"))
        guard !identifier.isEmpty, identifier.unicodeScalars.allSatisfy(plain.contains),
              team?.unicodeScalars.allSatisfy(plain.contains) ?? true else { return false }
        var text = "identifier \"\(identifier)\""
        if let team { text += " and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"" }

        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode
                               | kSecCSStrictValidate | kSecCSRestrictSymlinks)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// The developer team the copy that's running is signed by. Nil for one
    /// signed ad hoc.
    static var ownTeam: String? {
        var code: SecCode?
        var fixed: SecStaticCode?
        var information: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &fixed) == errSecSuccess, let fixed,
              SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let facts = information as? [String: Any] else { return nil }
        return facts[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // MARK: Swapping and starting

    /// Makes two things on the same volume change places. Done again, it
    /// puts them back.
    static func exchange(_ first: URL, _ second: URL) throws {
        // In one step where the volume can, so that there's never a moment
        // with nothing at either path.
        if renamex_np(first.path, second.path, UInt32(RENAME_SWAP)) == 0 { return }

        let files = FileManager.default
        let parked = second.deletingLastPathComponent().appendingPathComponent("parked-\(UUID().uuidString)")
        try files.moveItem(at: first, to: parked)
        do {
            try files.moveItem(at: second, to: first)
        } catch {
            try? files.moveItem(at: parked, to: first)
            throw error
        }
        do {
            try files.moveItem(at: parked, to: second)
        } catch {
            try? files.moveItem(at: first, to: second)
            try? files.moveItem(at: parked, to: first)
            throw error
        }
    }

    /// Starts the copy at a path as a second copy of the app, told to wait
    /// for this one to go. False when it wouldn't start.
    @MainActor
    static func start(_ app: URL) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        configuration.arguments = [afterUpdateFlag, String(ProcessInfo.processInfo.processIdentifier)]
        // What this copy was started with, the new one is started with too.
        configuration.environment = ProcessInfo.processInfo.environment.filter { $0.key.hasPrefix("NANANOTCH_") }
        return (try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)) != nil
    }
}

/// Keeps a download from being sent anywhere but GitHub's own servers.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(UpdateInstaller.mayFollow(request.url) ? request : nil)
    }
}
