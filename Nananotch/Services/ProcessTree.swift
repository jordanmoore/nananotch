import AppKit
import Darwin

/// Questions about running processes.
enum ProcessTree {
    static func isAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// The process that started this one. Asked of the kernel's process
    /// table, which answers for every process. The fuller per-process
    /// lookup refuses for ones owned by the system, and a terminal session
    /// has one of those in its ancestry: `login`, between the shell and
    /// Terminal.
    static func parent(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&name, UInt32(name.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let parent = info.kp_eproc.e_ppid
        return parent > 1 ? parent : nil
    }

    /// The terminal device a process is attached to, such as "/dev/ttys001".
    /// Nil for one that has no terminal.
    static func tty(of pid: Int32) -> String? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.e_tdev != 0, info.e_tdev != UInt32.max,
              let name = devname(dev_t(info.e_tdev), S_IFCHR) else { return nil }
        return "/dev/" + String(cString: name)
    }

    static func name(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// The Claude Code process a hook ran under. The helper's parent is either
    /// Claude Code itself or the shell it used to launch the hook.
    static func claudeProcess(from pid: Int32) -> Int32? {
        var current: Int32? = pid
        for _ in 0..<4 {
            guard let candidate = current else { return nil }
            if name(of: candidate)?.lowercased().contains("claude") == true { return candidate }
            current = parent(of: candidate)
        }
        return nil
    }

    /// The app a session's process belongs to: the terminal it runs in, or the
    /// desktop app that hosts it.
    ///
    /// Usually that's an ancestor of the process. Some terminals run their
    /// shells from a background helper instead, which has no windows of its
    /// own; then it's the app that helper belongs to, going by their names.
    static func owningApplication(of pid: Int32) -> NSRunningApplication? {
        var current: Int32? = pid
        var helperID: String?
        for _ in 0..<24 {
            guard let candidate = current else { break }
            if let app = NSRunningApplication(processIdentifier: candidate), app.activationPolicy == .regular { return app }
            // Not an app with windows. If it sits inside an app bundle, that
            // bundle's name is kept; the one nearest the top wins.
            if let id = executable(of: candidate).flatMap(bundleIdentifier(enclosing:)) { helperID = id }
            current = parent(of: candidate)
        }
        guard let helperID else { return nil }
        return NSWorkspace.shared.runningApplications.first { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier else { return false }
            return helperID == id || helperID.hasPrefix(id + ".")
        }
    }

    /// Where a process's program is on disk.
    static func executable(of pid: Int32) -> URL? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer))
    }

    /// The identifier of the app bundle a program sits inside, if it sits in one.
    static func bundleIdentifier(enclosing executable: URL) -> String? {
        var url = executable
        for _ in 0..<8 {
            url.deleteLastPathComponent()
            if url.pathExtension == "app" { return Bundle(url: url)?.bundleIdentifier }
            if url.path == "/" { break }
        }
        return nil
    }

    /// The program of the nearest ancestor that sits inside the named app
    /// bundle: the copy of a terminal's helper that is actually running the
    /// session.
    static func ancestorExecutable(of pid: Int32, inBundle identifier: String) -> URL? {
        var current: Int32? = pid
        for _ in 0..<24 {
            guard let candidate = current else { return nil }
            if let program = executable(of: candidate), bundleIdentifier(enclosing: program) == identifier { return program }
            current = parent(of: candidate)
        }
        return nil
    }

    /// One value from the environment a process was started with. Readable
    /// only for the person's own processes. Nothing else in the environment
    /// is kept or looked at.
    static func environmentValue(_ key: String, of pid: Int32) -> String? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        let argumentCount = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        func nextString() -> String? {
            guard index < size else { return nil }
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            defer { index += 1 }
            return String(decoding: buffer[start..<index], as: UTF8.self)
        }
        // The program's path, some padding, its arguments, then the environment.
        _ = nextString()
        while index < size, buffer[index] == 0 { index += 1 }
        for _ in 0..<max(argumentCount, 0) { _ = nextString() }
        let prefix = key + "="
        while let entry = nextString(), !entry.isEmpty {
            if entry.hasPrefix(prefix) { return String(entry.dropFirst(prefix.count)) }
        }
        return nil
    }
}
