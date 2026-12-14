import AppKit

// Nananotch has no Dock icon, no menu bar and no main window: it is the panel
// that hangs from the notch. So the app is started by hand rather than
// through a SwiftUI scene.

MainActor.assumeIsolated {
    #if DEBUG
    // Run with `--render <folder>`, it draws the panel's states to PNG files and exits.
    if let flag = CommandLine.arguments.firstIndex(of: "--render"), CommandLine.arguments.count > flag + 1 {
        PreviewRenderer.renderAll(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true))
        exit(0)
    }
    // Run with `--check-update`, it asks GitHub for the latest release, says
    // what it found and exits. A newer one it also downloads, checks and
    // throws away, to say whether it would have gone in.
    if CommandLine.arguments.contains("--check-update") {
        let done = DispatchSemaphore(value: 0)
        let app = Bundle.main.bundleURL
        let identifier = Bundle.main.bundleIdentifier ?? ""
        Task.detached {
            let release = await UpdateChecker.fetchLatest()
            let state = release.flatMap { UpdateChecker.state(latest: $0.tag, installed: UpdateChecker.installed) }
            print("installed \(UpdateChecker.installed), latest \(release?.tag ?? "no answer"): \(state.map { "\($0)" } ?? "unknown")")
            if let release, case .available = state {
                do {
                    let staged = try await UpdateInstaller.stage(release, for: app, identifier: identifier,
                                                                 installed: UpdateChecker.installed, team: UpdateInstaller.ownTeam)
                    staged.discard()
                    print("its zip passes every check\(release.digest == nil ? ", though GitHub gave no checksum for it" : "")")
                } catch {
                    print("its zip would not go in: \(error)")
                }
            }
            done.signal()
        }
        done.wait()
        exit(0)
    }
    #endif

    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
