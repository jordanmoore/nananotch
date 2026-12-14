import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var notch: NotchController?
    #if DEBUG
    private var debugSignals: [DispatchSourceSignal] = []
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        Typo.registerFonts()

        // Unit tests load inside the app; they want its code, not a live panel.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        // Started by the copy it has just replaced, it lets that one go first.
        start(after: UpdateInstaller.predecessor(in: CommandLine.arguments), noLaterThan: Date().addingTimeInterval(10))
    }

    private func start(after predecessor: pid_t?, noLaterThan deadline: Date) {
        if let predecessor, ProcessTree.isAlive(predecessor), Date() < deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.start(after: predecessor, noLaterThan: deadline)
            }
            return
        }

        // One panel is enough. A second copy steps aside.
        if let identifier = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }

        let model = AppModel()
        model.start()
        self.model = model
        notch = NotchController(model: model)

        #if DEBUG
        installDebugSignals()
        // Run with `--install-update`, it looks for a newer release and
        // installs it without Settings being opened.
        if CommandLine.arguments.contains("--install-update") { model.debugInstallUpdate() }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.stop()
    }

    #if DEBUG
    /// Development aids for checking the panel without a pointer or keyboard:
    /// `kill -USR1 <pid>` toggles it open, `kill -USR2 <pid>` saves a picture of
    /// the window and its geometry to the folder named by NANANOTCH_DEBUG_DIR.
    /// `-INFO` opens the keyboard list or steps it, `-WINCH` picks, `-HUP` closes,
    /// and `-URG` types the contents of type.txt in that folder.
    private func installDebugSignals() {
        func on(_ number: Int32, _ action: @escaping @MainActor () -> Void) {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { action() } }
            source.resume()
            debugSignals.append(source)
        }
        on(SIGUSR1) { [weak self] in
            guard let self, let model = self.model else { return }
            // "keyboard" in toggle.txt runs the keyboard's animation, without taking the keyboard.
            let folder = ProcessInfo.processInfo.environment["NANANOTCH_DEBUG_DIR"]
            let how = folder.flatMap { try? String(contentsOfFile: $0 + "/toggle.txt", encoding: .utf8) } ?? ""
            self.notch?.debugSetExpanded(!model.isExpanded, fromKeyboard: how.contains("keyboard"))
        }
        // The keyboard switcher, driven without a keyboard.
        on(SIGINFO) { [weak self] in self?.notch?.debugSwitcher("next") }
        on(SIGWINCH) { [weak self] in self?.notch?.debugSwitcher("commit") }
        on(SIGHUP) { [weak self] in self?.notch?.debugSwitcher("cancel") }
        // Types the contents of type.txt in the debug folder, as if at the keyboard.
        on(SIGURG) { [weak self] in
            guard let folder = ProcessInfo.processInfo.environment["NANANOTCH_DEBUG_DIR"],
                  let text = try? String(contentsOfFile: folder + "/type.txt", encoding: .utf8) else { return }
            self?.notch?.debugType(text)
        }
        on(SIGUSR2) { [weak self] in
            guard let self, let folder = ProcessInfo.processInfo.environment["NANANOTCH_DEBUG_DIR"] else { return }
            let directory = URL(fileURLWithPath: folder, isDirectory: true)
            self.notch?.debugCapture(to: directory.appendingPathComponent("window.png"))
            let report = (self.notch?.debugDescription ?? "") + "\nsessions \(self.model?.sessions ?? [])\nheadline \(String(describing: self.model?.headline))\n"
            try? report.write(to: directory.appendingPathComponent("state.txt"), atomically: true, encoding: .utf8)
            // How the panel has moved since the last report, sample by sample.
            try? MotionProbe.report().write(to: directory.appendingPathComponent("motion.txt"), atomically: true, encoding: .utf8)
        }
    }
    #endif
}
