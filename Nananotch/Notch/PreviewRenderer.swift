#if DEBUG
import AppKit
import SwiftUI

/// Draws the panel in each of its states to PNG files, with made-up content,
/// so the design can be looked over without waiting for Claude Code to get
/// into each state. Run the app with `--render <folder>`.
@MainActor
enum PreviewRenderer {
    private struct Scene {
        let name: String
        let height: CGFloat
        let model: AppModel
    }

    static func renderAll(to directory: URL) {
        Typo.registerFonts()
        LayerGlyph.drawsStatically = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for scene in scenes() {
            let view = Backdrop { IslandView(model: scene.model, expanded: scene.model.isExpanded) }
                .frame(width: 520, height: scene.height)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let png = bitmap.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: directory.appendingPathComponent(scene.name + ".png"))
        }
    }

    // MARK: Made-up content

    private static let now = Date()

    private static func hook(_ name: String, session: String, directory: String = "/Users/sam/Projects/harbour",
                             extra: [String: Any] = [:], reply: Bool = false) -> HookEvent {
        var hook: [String: Any] = ["hook_event_name": name, "session_id": session, "cwd": directory]
        hook.merge(extra) { _, new in new }
        return HookEvent(envelope: ["v": 1, "reply": reply, "hook": hook])!
    }

    private static func registry(_ id: String, name: String, directory: String, status: String, ago: TimeInterval) -> RegistryEntry {
        RegistryEntry(sessionID: id, pid: ProcessInfo.processInfo.processIdentifier, directory: directory, name: name,
                      status: status, statusUpdatedAt: now.addingTimeInterval(-ago))
    }

    private static let recents: [RecentSession] = [
        RecentSession(id: "local_r1", title: "Tide chart colours", directory: "/Users/sam/Projects/harbour", lastActivity: now.addingTimeInterval(-5 * 3600)),
        RecentSession(id: "local_r2", title: "Invoice export", directory: "/Users/sam/Projects/ledger", lastActivity: now.addingTimeInterval(-26 * 3600)),
        RecentSession(id: "local_r3", title: "Low-tide alerts by text", directory: "/Users/sam/Projects/harbour", lastActivity: now.addingTimeInterval(-3 * 86400)),
        RecentSession(id: "local_r4", title: "Café menu redesign", directory: "/Users/sam/Projects/site", lastActivity: now.addingTimeInterval(-6 * 86400)),
    ]

    private static func model(_ store: SessionStore, connected: Bool = true, prompts: Bool = true,
                              expanded: Bool, page: AppModel.Page = .overview, switcherSteps: Int? = nil, typed: String? = nil,
                              numbered: Bool = false, showsRecent: Bool = false, update: UpdateState = .unchecked,
                              install: UpdateInstall = .idle, placement: Placement = .replaceable) -> AppModel {
        let model = AppModel()
        let link = HookInstaller.State(reportsSessions: connected, answersPrompts: connected && prompts)
        model.loadPreview(store: store, link: link, expanded: expanded, page: page, switcherSteps: switcherSteps,
                          recents: recents, typed: typed, numbered: numbered, showsRecent: showsRecent, update: update,
                          install: install, placement: placement)
        return model
    }

    private static func scenes() -> [Scene] {
        var working = SessionStore()
        working.apply(registry: [registry("a", name: "Tide table importer", directory: "/Users/sam/Projects/harbour", status: "busy", ago: 84)], now: now)

        var attention = SessionStore()
        attention.apply(hook("UserPromptSubmit", session: "a"), now: now.addingTimeInterval(-40))
        attention.apply(hook("Notification", session: "a", extra: ["notification_type": "permission_prompt"]), now: now.addingTimeInterval(-5))

        var overview = SessionStore()
        overview.apply(registry: [
            registry("a", name: "Tide table importer", directory: "/Users/sam/Projects/harbour", status: "busy", ago: 84),
            registry("b", name: "Fix flaky ferry tests", directory: "/Users/sam/Projects/ferry-api", status: "idle", ago: 600),
            registry("c", name: "Homepage copy", directory: "/Users/sam/Projects/site", status: "idle", ago: 4000),
        ], now: now)
        overview.apply(hook("UserPromptSubmit", session: "a"), now: now.addingTimeInterval(-84))
        overview.apply(hook("PreToolUse", session: "a", extra: ["tool_name": "Edit"]), now: now.addingTimeInterval(-3))
        overview.apply(hook("UserPromptSubmit", session: "b", directory: "/Users/sam/Projects/ferry-api"), now: now.addingTimeInterval(-500))
        overview.apply(hook("Stop", session: "b", directory: "/Users/sam/Projects/ferry-api",
                            extra: ["last_assistant_message": "The retry was masking a timezone bug; all 48 tests pass now."]),
                       now: now.addingTimeInterval(-190))

        var approval = SessionStore()
        approval.apply(registry: [
            registry("a", name: "Tide table importer", directory: "/Users/sam/Projects/harbour", status: "busy", ago: 310),
            registry("b", name: "Fix flaky ferry tests", directory: "/Users/sam/Projects/ferry-api", status: "busy", ago: 42),
        ], now: now)
        approval.apply(hook("UserPromptSubmit", session: "a"), now: now.addingTimeInterval(-310))
        approval.apply(hook("PermissionRequest", session: "a", extra: [
            "tool_name": "Bash",
            "tool_input": ["command": "git push origin tide-table-importer", "description": "Push the branch to origin"],
            "permission_suggestions": [[
                "type": "addRules", "behavior": "allow", "destination": "localSettings",
                "rules": [["toolName": "Bash", "ruleContent": "git push:*"]],
            ]],
        ], reply: true), requestID: UUID(), now: now.addingTimeInterval(-8))
        approval.apply(hook("UserPromptSubmit", session: "b", directory: "/Users/sam/Projects/ferry-api"), now: now.addingTimeInterval(-42))

        var question = SessionStore()
        question.apply(registry: [registry("a", name: "Tide table importer", directory: "/Users/sam/Projects/harbour", status: "busy", ago: 200)], now: now)
        question.apply(hook("UserPromptSubmit", session: "a"), now: now.addingTimeInterval(-200))
        question.apply(hook("PermissionRequest", session: "a", extra: [
            "tool_name": "AskUserQuestion",
            "tool_input": ["questions": [[
                "question": "Which timezone should the tide times be stored in?",
                "header": "Timezone",
                "multiSelect": false,
                "options": [
                    ["label": "UTC", "description": "Convert on display"],
                    ["label": "Port local time", "description": "Store as published"],
                ],
            ]]],
        ], reply: true), requestID: UUID(), now: now.addingTimeInterval(-6))

        var decisions = SessionStore()
        decisions.apply(registry: [
            registry("a", name: "Tide table importer", directory: "/Users/sam/Projects/harbour", status: "busy", ago: 310),
            registry("b", name: "Fix flaky ferry tests", directory: "/Users/sam/Projects/ferry-api", status: "busy", ago: 42),
            registry("c", name: "Homepage copy", directory: "/Users/sam/Projects/site", status: "busy", ago: 900),
        ], now: now)
        decisions.apply(hook("UserPromptSubmit", session: "a"), now: now.addingTimeInterval(-310))
        decisions.apply(hook("Notification", session: "a", extra: ["notification_type": "permission_prompt"]), now: now.addingTimeInterval(-8))
        decisions.apply(hook("UserPromptSubmit", session: "b", directory: "/Users/sam/Projects/ferry-api"), now: now.addingTimeInterval(-42))
        decisions.apply(hook("UserPromptSubmit", session: "c", directory: "/Users/sam/Projects/site"), now: now.addingTimeInterval(-900))
        decisions.apply(hook("PreToolUse", session: "c", directory: "/Users/sam/Projects/site", extra: ["tool_name": "AskUserQuestion"]), now: now.addingTimeInterval(-60))

        // A session with no name of its own: its row has one line, not two.
        var untitled = SessionStore()
        untitled.apply(hook("UserPromptSubmit", session: "a"), now: now.addingTimeInterval(-30))

        // One finished turn, not yet looked at, and nothing else going on.
        var unread = SessionStore()
        unread.apply(registry: [registry("a", name: "Tide table importer", directory: "/Users/sam/Projects/harbour", status: "idle", ago: 40)], now: now)
        unread.apply(hook("UserPromptSubmit", session: "a"), now: now.addingTimeInterval(-90))
        unread.apply(hook("Stop", session: "a", extra: ["last_assistant_message": "Imported 412 rows; two were skipped as duplicates."]), now: now.addingTimeInterval(-40))

        return [
            Scene(name: "18-closed-unread", height: 120, model: model(unread, expanded: false)),
            Scene(name: "16-one-line-pointer", height: 240, model: model(untitled, expanded: true)),
            Scene(name: "17-one-line-keys", height: 240, model: model(untitled, expanded: true, switcherSteps: 0)),
            Scene(name: "1-closed-working", height: 120, model: model(working, expanded: false)),
            Scene(name: "2-closed-needs-you", height: 120, model: model(attention, expanded: false)),
            Scene(name: "3-open-overview", height: 520, model: model(overview, expanded: true)),
            Scene(name: "4-open-approval", height: 600, model: model(approval, expanded: true)),
            Scene(name: "5-open-question", height: 600, model: model(question, expanded: true)),
            Scene(name: "6-open-empty", height: 340, model: model(SessionStore(), connected: false, expanded: true)),
            Scene(name: "7-open-settings", height: 640, model: model(overview, expanded: true, page: .settings)),
            Scene(name: "19-settings-update", height: 640, model: model(overview, expanded: true, page: .settings, update: .available("0.2.0"))),
            Scene(name: "20-open-update", height: 520, model: model(overview, expanded: true, update: .available("0.2.0"))),
            Scene(name: "21-settings-current", height: 640, model: model(overview, expanded: true, page: .settings, update: .current)),
            Scene(name: "22-settings-update-elsewhere", height: 640, model: model(overview, expanded: true, page: .settings, update: .available("0.2.0"), placement: .temporary)),
            Scene(name: "23-settings-downloading", height: 640, model: model(overview, expanded: true, page: .settings, update: .available("0.2.0"), install: .downloading("0.2.0"))),
            Scene(name: "24-settings-update-failed", height: 640, model: model(overview, expanded: true, page: .settings, update: .available("0.2.0"), install: .failed(.replace))),
            Scene(name: "8-switching", height: 520, model: model(overview, expanded: true, switcherSteps: 1)),
            Scene(name: "12-numbered", height: 520, model: model(overview, expanded: true, switcherSteps: 0, numbered: true)),
            Scene(name: "13-decisions", height: 520, model: model(decisions, expanded: true)),
            Scene(name: "14-approval-keys", height: 600, model: model(approval, expanded: true, switcherSteps: 0)),
            Scene(name: "15-question-keys", height: 600, model: model(question, expanded: true, switcherSteps: 0)),
            Scene(name: "9-search-empty", height: 520, model: model(overview, expanded: true, typed: "")),
            Scene(name: "10-search-typed", height: 330, model: model(overview, expanded: true, typed: "tide")),
            Scene(name: "11-search-no-match", height: 180, model: model(overview, expanded: true, typed: "zebra")),
        ]
    }
}

/// A stand-in desktop: wallpaper, a menu bar, and the hardware notch.
private struct Backdrop<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.86, green: 0.84, blue: 0.8), Color(red: 0.72, green: 0.74, blue: 0.78)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 18) {
                Text("Finder").fontWeight(.semibold)
                Text("File")
                Text("Edit")
                Spacer()
                Text("Sat 12 Dec  18:42")
            }
            .font(.system(size: 13))
            .foregroundStyle(.black.opacity(0.8))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(Color.white.opacity(0.35))
            NotchShape(topRadius: 0, bottomRadius: 9)
                .fill(Color.black)
                .frame(width: 185, height: 32)
            content()
        }
    }
}
#endif
