<p align="center"><img src="docs/icon.png" width="128" height="128" alt=""></p>

# Nananotch

A banana in your Mac's notch when Claude Code needs your attention.

Nananotch hangs from the MacBook notch and shows what your Claude Code sessions are doing. Rest the pointer on the notch, or press ⌥Tab from anywhere, and a list drops down that takes you straight to the session that needs you, or lets you answer its question there.

![The open panel](docs/overview.png)

## Install

1. Download `Nananotch.zip` from the [latest release](../../releases/latest) and unzip it.
2. Move Nananotch to your Applications folder and open it.
3. This release isn't notarised by Apple, so macOS won't open it the first time. Choose Done on the warning, open System Settings → Privacy & Security, scroll down to Security and choose Open Anyway. On macOS 14, Control-click the app and choose Open instead.
4. Rest the pointer on the notch, choose the gear, and press Connect beside "Claude Code (CLI)". Without that it still lists your sessions; connected, it knows exactly what each is doing and can answer prompts.

It needs macOS 14 or later, and works with Claude Code in a terminal and in the Claude desktop app. There's no Dock icon and no menu bar item: the notch is the whole app. Quit it from the gear.

### Updating

Once a day Nananotch asks GitHub whether there's a newer release. When there is, a small dot appears on the gear, and Settings has an Update button. "Check now" in Settings looks straight away.

Update downloads the release, checks it, puts it in the place of the copy that's running and starts it. The notch goes for a moment and comes back as the new version. Nothing on disk changes until the download has passed its checks, and if the new version won't start, the old one is put back.

That needs Nananotch to be somewhere it can replace itself, which is what step 2 of installing is for. Opened straight from the Downloads folder, macOS runs it from a read-only copy, and the button is Download instead: it opens the release page. Updating is then installing again: quit Nananotch, replace it with the new copy and open it. Releases aren't notarised, so macOS asks for Open Anyway each time you install one by hand.

## What it shows

With the panel closed, one small mark sits just to the left of the notch:

- **A drifting wave and a clock** while Claude is working.
- **A small white block** when a session has stopped for a decision. It comes ahead of the others.
- **A banana** when a turn has finished and you haven't looked at it yet.

With nothing going on, nothing is drawn.

Open, the panel has:

- **Your open sessions**, in the order they need you: blocked on a prompt, finished and unread, still working, idle. Click one to go to it.
- **Prompts.** When a session asks permission to run something, the command is there with Allow and Deny, and Claude Code's own "don't ask again" between them when it offers one. A multiple-choice question shows its choices.
- **Search.** Finds any session by its title or folder, open or not.

![Searching](docs/search.png)

**Sounds** are off until you turn on "Enable UI sounds" in Settings. Then there are three: a drip as you move through the list, a drop into water when a turn finishes, and a note that bends up like a question when a session stops for a decision.

On a display without a notch, one is drawn in the middle of the top edge while there's something to show. With "Follow active display" on in Settings, the panel moves to whichever display you're working on.

## Keys

| Key | What it does |
| --- | --- |
| ⌥Tab | Opens the list from anywhere, with the session that most needs you picked. It stays open when you let go. ⌥Tab again closes it. |
| Tab, ↓, ↑ | Move through the list. |
| Return | Opens the picked session. On a prompt, gives the answer shown in white. |
| Tab, on a prompt | Moves the white button to the next answer. |
| Space | Goes straight to the session that most needs you. With none that does, it goes back to the session you were in before this one, so ⌥Tab Space twice takes you there and back. Once you've moved the pick, it opens that row. The row is marked with a Space key. |
| ⌥ and a number | Hold ⌥ and the rows are numbered. ⌥1 to ⌥9 open that row. |
| / or just typing | Searches every session. |
| Esc | Closes the list. |

If the pointer opened the panel, ↓ and ↑ work too once the pointer is on the list, starting from the row it's on.

Nananotch can't see which session an app is showing. It takes you to be in the last session you went to through the notch, or sent a prompt to, when that session's app is the one in front. Sending a prompt only counts once Claude Code is connected.

The shortcut can be switched off in Settings. It can't be changed yet.

## Where the information comes from

Nananotch never talks to Anthropic and never touches your Claude login. Everything it shows is handed to it by Claude Code on this Mac.

**Out of the box** it reads the folder where Claude Code lists its running sessions (`~/.claude/sessions`). That gives the session names and whether each is busy, which is enough for the wave and the banana. This folder isn't a documented interface, so it's treated as a bonus: if it changes or disappears, the app carries on without it.

**Search** reads the Claude desktop app's own list of sessions, one small record each in `~/Library/Application Support/Claude/claude-code-sessions`. It takes four things from a record: the session's id, title, folder and when it was last used. It never opens a transcript. Like the sessions folder, this isn't a documented interface; if it's missing, search covers open sessions only.

**Spare sessions.** The Claude desktop app starts a session ahead of time, so that a new chat is ready the moment you open one. Until you begin it the app keeps no record for it, and Nananotch leaves it out: it isn't a session you've started, whatever its process says it is doing.

**Compaction.** Claude Code compacts a session that has gone unused for most of an hour, by itself, so that it's ready for your next turn. Nananotch doesn't count that as the session working: nothing was asked of it and nothing comes of it that you'd look at. A compaction part-way through a turn shows as "Compacting" and the turn carries on.

**Connected** (the gear → Connect) it adds hooks for the main session events to `~/.claude/settings.json`, so sessions report exactly what they're doing: thinking, running a command, editing, waiting for approval. A copy of the file as it was is kept in `settings.nananotch-backup.json` beside it. Disconnect removes every entry.

The hooks run `nananotch-hook`, a small helper copied to `~/Library/Application Support/Nananotch/`. It forwards what Claude Code gives it to the app over a local socket and exits. With the app closed it does nothing and prints nothing.

**Answer prompts here** is on from the moment you connect and can be switched off in Settings. It adds one more hook, for permission requests. The helper waits while the notch shows the request, and your answer is passed back as the decision. Claude Code's own prompt stays up the whole time, and whichever is answered first wins. The middle answer hands back the suggestion Claude Code itself made, unchanged, and only when that suggestion allows something specific: a rule, a folder, or edits. The notch never passes back one that would stop Claude Code asking about everything.

**Going to a session.** A session hosted by the Claude desktop app is opened with the app's own link for it, `claude://code/continue?session=…`. One running in Terminal brings Terminal forward and selects its tab; macOS asks once whether Nananotch may control Terminal, and if you say no Terminal simply comes forward. One running in Rex brings Rex forward and asks it, with Rex's own command line, to show the session's tab; Rex does that only with Remote Control switched on in its settings, under General. Any other terminal app is brought forward and no more.

**Updates.** Once a day the app sends one request to GitHub's public API, asking for the latest release of this repository. Pressing Update asks once more and then downloads that release's zip, and the zip's signature, from GitHub. Each request carries the app's name and version and nothing about you or your sessions, and these are the only things Nananotch ever sends over the network. To stop it looking by itself, run `defaults write uk.co.jordanm.Nananotch checksForUpdates -bool NO`; "Check now" in Settings still works.

The zip is only ever fetched over HTTPS from this repository's releases, and that isn't what it's trusted for. Each release's zip is signed with a key whose private half isn't in this repository or on GitHub. The app carries the public half and refuses a zip without that signature, so changing what GitHub serves isn't enough to get something installed. Before it replaces anything, the zip also has to match the checksum GitHub publishes for it, hold this app at the version that was asked for, and have a code signature that holds together.

**The keyboard.** The shortcut is registered with the system's hot key service, which reports that one shortcut and nothing else. While the list is up, a small invisible window of the app's own holds the keyboard, the way Spotlight's does, and hands it back the moment the list closes. Neither needs Accessibility or Input Monitoring permission, and nothing typed anywhere else is ever seen.

### What it can't do

- **Sessions in a terminal that aren't running** don't appear in search. Only the desktop app keeps a list that can be opened by link.
- **Approvals the Claude app gives itself.** When Claude asks to use an app on your Mac, the Claude app's own dialog says which, and only its answer counts. The notch shows the session as waiting and takes you to it.
- **The desktop app's own buttons.** The suggestions it shows under a reply aren't exposed to other programs, so they can't be pressed from the notch.
- **Input methods.** The search field takes typing key by key, not through a system text field, so input methods for languages such as Japanese and Chinese don't work in it yet.

## Build

Built with Xcode 27. The deployment target is macOS 14, though so far it has only been run on macOS 27.

```sh
xcodegen generate   # only after changing project.yml
xcodebuild -project Nananotch.xcodeproj -scheme Nananotch -configuration Release -derivedDataPath build build
open build/Build/Products/Release/Nananotch.app
```

Or open `Nananotch.xcodeproj` and run.

```sh
xcodebuild -project Nananotch.xcodeproj -scheme Nananotch -derivedDataPath build test
```

A debug build can draw every state of the panel to PNG files with made-up content, which is the quick way to look over a design change:

```sh
build/Build/Products/Debug/Nananotch.app/Contents/MacOS/Nananotch --render /tmp/nananotch-previews
```

Run with `--check-update` instead, it asks GitHub for the latest release, prints what it found and exits. A release newer than the build is also downloaded, checked and thrown away, to say whether it would have installed.

An update can be tried without publishing one. With `NANANOTCH_UPDATE_SOURCE` set to a folder that holds a `latest.json` in the shape of GitHub's answer, a `Nananotch.zip` and its `Nananotch.zip.sig`, a debug build takes its releases from there, and run with `--install-update` it installs the one it finds. `NANANOTCH_UPDATE_KEY` gives the public half of the key that trial release is signed with, so the real key needn't sign anything that isn't a release.

## Release

```sh
scripts/release.sh
```

builds the app for Intel and Apple silicon and zips it into `dist/Nananotch.zip`, ready to attach to a GitHub release. Keeping that file name means `releases/latest/download/Nananotch.zip` always points at the newest one.

It then signs the zip with the update key into `dist/Nananotch.zip.sig`, which goes on the release beside the zip. Copies already installed take a release as an update only with that file; without it they offer the release as a download. The key's private half lives in the login keychain of whoever makes releases, as a password named "Nananotch update signing key", and nothing prints it. It's worth a copy somewhere safe: with the key lost, a new one has to go out in a release people install by hand.

```sh
swift scripts/update-key.swift generate
```

makes a key, once, and prints its public half. A fork that makes its own releases needs its own key, with that public half in `UpdateInstaller.signingKey` and its own repository in the addresses in `UpdateChecker` and `UpdateInstaller`.

By default the app is signed ad hoc, which is why step 3 of installing exists. With a Developer ID certificate from Apple the script signs and notarises it, and that step goes away:

```sh
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" NOTARY_PROFILE="nananotch" scripts/release.sh
```

The app can't be sandboxed (it reads `~/.claude` and is run by Claude Code's hooks), so it ships outside the Mac App Store.

## Source

```
Nananotch/
  main.swift, AppDelegate.swift   start-up
  Notch/        the window, pointer handling, the panel's outline and root view
  Views/        search, sessions, settings, controls, type and colour
  Model/        sessions and their states, the switcher and search, the app's state
  Services/     the helper's socket, the session folder, the settings installer, sounds, the update check and installer
  Resources/    Inter, the sounds, and their licences
NananotchHook/  the helper Claude Code runs
Shared/         what the app and helper agree on
NananotchTests/
scripts/        the release build
```

## Credits

Nananotch is released under the [MIT licence](LICENSE).

The typeface is [Inter](https://rsms.me/inter/), bundled under the SIL Open Font License 1.1. Inter's licence is in [Nananotch/Resources/Inter-LICENSE.txt](Nananotch/Resources/Inter-LICENSE.txt) and ships inside the app.

Its sounds are the select, ready and attention cues from the Bubble set of [Cuelume](https://cuelume.dev) by Daniel Belyi, used under the MIT licence. Cuelume makes its sounds in the browser as they play; the files in [Nananotch/Resources/Sounds](Nananotch/Resources/Sounds) are recordings of its output. Cuelume's licence is in [Nananotch/Resources/Cuelume-LICENSE.txt](Nananotch/Resources/Cuelume-LICENSE.txt) and ships inside the app.

Made by [Jordan Moore](https://jordanm.co.uk).
