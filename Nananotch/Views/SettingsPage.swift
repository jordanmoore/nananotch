import SwiftUI

/// The few things there are to set, shown in the panel itself.
struct SettingsPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "Settings")
                .padding(.bottom, 4)

            SettingRow(
                title: "Claude Code (CLI)",
                detail: model.isConnected
                    ? "Connected."
                    : "Adds hooks to ~/.claude/settings.json so sessions say what they're doing. A copy of the file as it was is kept beside it."
            ) {
                if model.isConnected {
                    NotchButton(title: "Disconnect") { model.disconnect() }
                } else {
                    NotchButton(title: "Connect", kind: .primary) { model.connect() }
                }
            }

            SettingRow(
                title: "Answer prompts here",
                detail: model.isConnected
                    ? "Allow or deny from the notch. Claude Code's own prompt still works."
                    : "Needs Claude Code connected, above."
            ) {
                NotchSwitch(
                    isOn: Binding(get: { model.link.answersPrompts }, set: { model.setAnswersPrompts($0) }),
                    isEnabled: model.isConnected
                )
            }

            SettingRow(title: "Switch sessions", detail: "Opens the list from anywhere.") {
                HStack(spacing: 10) {
                    Keycaps(keys: Shortcut.switchSessions.keycaps)
                    NotchSwitch(isOn: Binding(get: { model.switcherEnabled }, set: { model.setSwitcherEnabled($0) }))
                }
            }

            // Asked the other way round from how it's kept: on means the
            // panel doesn't animate.
            SettingRow(title: "Reduce animations", detail: "Open in 0ms instead of 400ms but lose 5% of the fun.") {
                NotchSwitch(isOn: Binding(get: { !model.animatesPanel }, set: { model.setAnimatesPanel(!$0) }))
            }

            SettingRow(title: "Enable UI sounds", detail: "For moving through the list, a banana and a decision.") {
                NotchSwitch(isOn: Binding(get: { model.playsSounds }, set: { model.setPlaysSounds($0) }))
            }

            SettingRow(title: "Follow active display", detail: "Shows on whichever display you're working on.") {
                NotchSwitch(isOn: Binding(get: { model.followsActiveDisplay }, set: { model.setFollowsActiveDisplay($0) }))
            }

            SettingRow(title: "Open at login", detail: "Start Nananotch when you log in.") {
                NotchSwitch(isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
            }

            SettingRow(title: "Updates", detail: updateDetail) {
                switch (model.update, model.install) {
                case (_, .downloading), (_, .installing):
                    // Still there while it works, so nothing in the row shifts.
                    NotchButton(title: "Update", kind: .primary) {}
                        .opacity(0.5)
                        .allowsHitTesting(false)
                case (.available, .failed(.download)):
                    // Worth another go: nothing was wrong but the connection.
                    NotchButton(title: "Update", kind: .primary) { model.installUpdate() }
                case (.available, .failed):
                    NotchButton(title: "Download", kind: .primary) { model.openUpdate() }
                case (.available, .idle):
                    if model.placement == .replaceable {
                        NotchButton(title: "Update", kind: .primary) { model.installUpdate() }
                    } else {
                        NotchButton(title: "Download", kind: .primary) { model.openUpdate() }
                    }
                case (.checking, _):
                    NotchButton(title: "Check now") {}
                        .opacity(0.5)
                        .allowsHitTesting(false)
                case (.unchecked, _), (.current, _), (.failed, _):
                    NotchButton(title: "Check now") { model.checkForUpdates() }
                }
            }

            if let error = model.linkError {
                Text(error)
                    .type(12)
                    .foregroundStyle(Palette.attention)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Layout.rowPadding)
                    .padding(.top, 4)
            }

            HStack {
                Credit()
                    .help("Version \(version)")
                Spacer()
                NotchButton(title: "Quit Nananotch") { model.quit() }
            }
            .padding(.horizontal, Layout.rowPadding)
            .padding(.top, 10)
        }
    }

    private var updateDetail: String {
        switch model.install {
        case .downloading(let version): return "Downloading version \(version)…"
        case .installing(let version): return "Installing version \(version)…"
        case .failed(.download): return "Couldn't download the new version. Try again in a while."
        case .failed(.rejected): return "The download didn't pass its checks, so nothing was changed. Get it from GitHub instead."
        case .failed(.replace): return "Nananotch couldn't replace itself here. Download the new version instead."
        case .failed(.launch): return "The new version wouldn't open, so this one was kept. Download it instead."
        case .idle: break
        }
        switch model.update {
        case .unchecked: return model.checksForUpdates ? "Looks for a new version once a day." : "Looks only when you ask."
        case .checking: return "Checking…"
        case .current: return "You have the latest version."
        case .available(let version):
            // Run from a download that hasn't been moved, there's nowhere to put the new one.
            return model.placement == .temporary
                ? "Version \(version) is available. Move Nananotch to your Applications folder to update from here."
                : "Version \(version) is available."
        case .failed: return "Couldn't reach GitHub. Try again in a while."
        }
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}

/// The app's name beside its banana, and who made it, at the foot of the
/// settings: the maker's name is a link to his site.
private struct Credit: View {
    private static let site = URL(string: "https://jordanm.co.uk")
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("🍌")
                .font(.system(size: 12))
                .padding(.trailing, 5)
                .accessibilityHidden(true)
            // Set like a row's title, so it reads as the name and not as a sentence.
            Text("Nananotch")
                .rowTitle()
                .foregroundStyle(Palette.ink)
            Text(" by ")
            Button {
                if let site = Self.site { NSWorkspace.shared.open(site) }
            } label: {
                Text("Jordan Moore")
                    .underline()
                    .foregroundStyle(hovering ? Palette.ink : Palette.muted)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
            .accessibilityLabel("Jordan Moore's website")
        }
        .type(12)
        .foregroundStyle(Palette.muted)
    }
}

/// A setting: its name over a muted explanation, control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .rowTitle()
                    .foregroundStyle(Palette.ink)
                Text(detail)
                    .rowDetail()
                    .foregroundStyle(Palette.detail)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            control()
        }
        .padding(.horizontal, Layout.rowPadding)
        .padding(.vertical, 7)
    }
}
