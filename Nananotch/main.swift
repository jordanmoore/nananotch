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
    // what it found and exits.
    if CommandLine.arguments.contains("--check-update") {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            let tag = await UpdateChecker.fetchLatestTag()
            let state = tag.flatMap { UpdateChecker.state(latest: $0, installed: UpdateChecker.installed) }
            print("installed \(UpdateChecker.installed), latest \(tag ?? "no answer"): \(state.map { "\($0)" } ?? "unknown")")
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
