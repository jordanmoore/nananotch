import Foundation

// nananotch-hook — the small program Claude Code runs on the app's behalf.
//
// It reads a hook payload on stdin and hands it to the app. It never blocks a
// session for long and prints nothing unless the app answers, so with the app
// closed Claude Code behaves exactly as it would without it.

signal(SIGPIPE, SIG_IGN)

HookForwarder.run(input: FileHandle.standardInput.readDataToEndOfFile())
exit(0)

enum HookForwarder {
    static func run(input: Data) {
        guard let payload = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              let event = payload["hook_event_name"] as? String else { return }

        let wantsReply = Wire.repliableEvents.contains(event)
        let envelope: [String: Any] = [
            "v": Wire.version,
            "pid": Int(getppid()),
            "reply": wantsReply,
            "hook": payload,
        ]
        guard var line = try? JSONSerialization.data(withJSONObject: envelope) else { return }
        line.append(0x0A)

        guard let descriptor = UnixSocket.connect(to: Wire.socketURL.path) else { return }
        defer { close(descriptor) }
        guard UnixSocket.writeAll(descriptor, line), wantsReply else { return }

        // The app answers with the text to print, or closes to leave the
        // decision with Claude Code's own prompt.
        guard let answer = UnixSocket.readLine(descriptor, timeout: Wire.replyTimeout), !answer.isEmpty else { return }
        FileHandle.standardOutput.write(answer)
        FileHandle.standardOutput.write(Data([0x0A]))
    }
}
