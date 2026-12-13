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
    #endif

    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
