import Foundation

/// The app's connection to Claude Code: its hooks in Claude Code's settings
/// file, and the helper program those hooks run.
///
/// Nothing here runs until the person asks for it. Every change keeps a copy
/// of the settings file as it was, and refuses to write at all if the file
/// can't be read back exactly.
struct ClaudeLink {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    var settingsURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/settings.json")
    var supportDirectory = Wire.supportDirectory
    var bundledHelper = Bundle.main.url(forAuxiliaryExecutable: "nananotch-hook")

    var helperURL: URL { supportDirectory.appendingPathComponent("nananotch-hook") }

    /// The settings file as it stood before the most recent change.
    var backupURL: URL {
        resolvedSettingsURL.deletingLastPathComponent().appendingPathComponent("settings.nananotch-backup.json")
    }

    /// Where the helper lived while the app went by an earlier name. It only
    /// matters on a Mac that was connected back then: connecting or
    /// disconnecting clears the hooks left pointing there.
    private var formerHelperPaths: [String] {
        [supportDirectory.deletingLastPathComponent().appendingPathComponent("Notch Hole/notch-hole-hook").path]
    }

    private var installer: HookInstaller {
        HookInstaller(helperPath: helperURL.path, formerHelperPaths: formerHelperPaths)
    }

    /// Settings kept through a dotfiles manager are often a symlink. Writing
    /// goes to the real file so the link survives.
    private var resolvedSettingsURL: URL { settingsURL.resolvingSymlinksInPath() }

    // MARK: State

    func state() -> HookInstaller.State {
        guard let settings = try? readSettings().document else { return HookInstaller.State() }
        // Hooks without the program they run are as good as absent.
        guard FileManager.default.isExecutableFile(atPath: helperURL.path) else { return HookInstaller.State() }
        return installer.state(of: settings)
    }

    // MARK: Connecting

    func connect(answerPrompts: Bool) throws {
        try installHelper()
        var (settings, original) = try readSettings()
        try installer.install(into: &settings, answerPrompts: answerPrompts)
        try writeSettings(settings, replacing: original)
    }

    func disconnect() throws {
        var (settings, original) = try readSettings()
        try installer.uninstall(from: &settings)
        try writeSettings(settings, replacing: original)
        try? FileManager.default.removeItem(at: helperURL)
    }

    /// Brings the installed helper up to date with the one in the app, so
    /// updating the app updates it too. Does nothing unless already connected.
    func refreshHelper() {
        guard let bundledHelper, FileManager.default.fileExists(atPath: helperURL.path),
              !FileManager.default.contentsEqual(atPath: bundledHelper.path, andPath: helperURL.path) else { return }
        try? installHelper()
    }

    private func installHelper() throws {
        guard let bundledHelper else { throw Failure(message: "The helper is missing from the app.") }
        let files = FileManager.default
        do {
            try files.createDirectory(at: supportDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Copy beside the destination, then swap, so a session running a
            // hook at this moment never finds half a file.
            let staging = supportDirectory.appendingPathComponent("nananotch-hook.\(ProcessInfo.processInfo.processIdentifier).new")
            try? files.removeItem(at: staging)
            try files.copyItem(at: bundledHelper, to: staging)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staging.path)
            guard rename(staging.path, helperURL.path) == 0 else {
                try? files.removeItem(at: staging)
                throw Failure(message: "Couldn't put the helper in place.")
            }
        } catch let failure as Failure {
            throw failure
        } catch {
            throw Failure(message: "Couldn't install the helper: \(error.localizedDescription)")
        }
    }

    // MARK: Settings file

    private func readSettings() throws -> (document: JSONValue, original: Data?) {
        let url = resolvedSettingsURL
        guard FileManager.default.fileExists(atPath: url.path) else { return (.emptyObject, nil) }
        guard let data = try? Data(contentsOf: url) else {
            throw Failure(message: "Couldn't read Claude Code's settings file.")
        }
        if data.allSatisfy({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) { return (.emptyObject, data) }

        guard let document = try? JSONValue.parse(data) else {
            throw Failure(message: "Claude Code's settings file isn't valid JSON, so it was left alone.")
        }
        // Proof that reading and re-writing loses nothing: Foundation's parser
        // must see the same document before and after the round trip.
        guard let before = try? JSONSerialization.jsonObject(with: data) as? NSDictionary,
              let after = try? JSONSerialization.jsonObject(with: Data(document.serialized().utf8)) as? NSDictionary,
              before == after else {
            throw Failure(message: "Claude Code's settings file couldn't be read back exactly, so it was left alone.")
        }
        return (document, data)
    }

    private func writeSettings(_ settings: JSONValue, replacing original: Data?) throws {
        let url = resolvedSettingsURL
        let files = FileManager.default
        let text = settings.serialized()
        guard (try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil else {
            throw Failure(message: "The new settings didn't come out as valid JSON, so nothing was written.")
        }
        do {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let permissions = (try? files.attributesOfItem(atPath: url.path))?[.posixPermissions]
            if let original {
                try original.write(to: backupURL, options: .atomic)
            }
            try Data(text.utf8).write(to: url, options: .atomic)
            if let permissions {
                try? files.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
            }
        } catch {
            throw Failure(message: "Couldn't write Claude Code's settings file: \(error.localizedDescription)")
        }
    }
}
