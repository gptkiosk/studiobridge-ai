# Agent handoff: interface, icon, logo and look

Written 2026-12-03 for an agent taking over the visual side of StudioBridge AI: screen design,
icon art, logo, and overall look and feel. It covers what the app does, where the interface
code is, the rules that code must follow, and how to build, deploy and test on the studio Mac
from another machine.

Everything here was true of branch `feature/record-learn` at commit `91b55bb` on that date.
Check the current branch and the [verification log](STATUS.md) before relying on it.

## The job

The owner wants the controls to be intuitive, modern and easy to understand for someone with
little music experience. The interface works but was built feature-first. Open visual work:

- **No app icon exists.** The bundle has no icon file and `Info.plist` names none, so the Dock
  and Finder show the generic application icon.
- **No logo.** The header uses the SF Symbol `waveform.circle.fill` beside the word
  "StudioBridge". The menu bar item uses the SF Symbol `pianokeys`.
- **All iconography is SF Symbols.** No custom artwork is in the repository.
- **Some screens have a lot of empty space** (Learn and Record especially) and the six tabs
  were added one at a time, so spacing, type sizes and control styles are not fully consistent.
- **Nobody but the builder has reviewed the look.** The owner has seen builds on the studio Mac
  but has given no feedback on the Record or Learn screens yet.

The owner sent photos of the three devices earlier; the pad grid and keyboard strip are drawn
after them (pale pads lit from the centre, a red felt line above the keys). The photos are not
in the repository.

## What the app is

A macOS app for a home studio: a Yamaha P-125 piano, a Native Instruments Maschine Mikro MK3
pad controller and a Yamaha MG10XU mixer with two microphones, on a Mid-2014 Intel MacBook Pro
running Ableton Live 12 Intro. It lets a beginner make a finished song with AI filling in what
they cannot play.

| Tab | Purpose | View file |
| --- | --- | --- |
| Create | Pick a reference song, get an original song idea, generate and split the music | `SongView.swift` |
| Learn | AI-suggested drum and piano parts, shown on lit pads and keys | `LearnView.swift` |
| Sing | Lyrics that follow the music, with singing guidance | `LyricsView.swift` |
| Record | Record voice, instruments and pad drums as takes; save the finished song | `RecordView.swift` |
| Mix | Three-row deck, instrument switches, splitter, metronome, devices | `DeckView.swift` |
| Hardware | Pad deck, keyboard split, MIDI monitor | `ConsoleView.swift`, `PadDeckView.swift` |

The [user guide](USER-GUIDE.md) describes every control. The pictures in
[`docs/screenshots/`](screenshots/) show each screen as it is now.

## Where the interface code is

Two targets in one Swift package:

- `Sources/StudioBridgeCore/`: all logic, no views. Unit tested. **Visual work should rarely
  need to touch it.**
- `Sources/StudioBridgeAI/`: the AppKit entry point and every SwiftUI view, about 3,100 lines.

| File | Contents |
| --- | --- |
| `Theme.swift` | Colours, gradients, corner radius, and the three button styles (`PrimaryButtonStyle`, `SoftButtonStyle`, `RoundButtonStyle`) plus `StatusText`. **Start here.** |
| `ConsoleView.swift` | The window's root view: header, `TabBar`, `Card`, `StatusChip`, and the Hardware tab |
| `AppDelegate.swift` | Window creation (dark, transparent title bar, 980 x 720, minimum 900 x 660), the menu bar item, the main menu |
| `SongView.swift`, `LearnView.swift`, `LyricsView.swift`, `RecordView.swift`, `DeckView.swift` | One tab each |
| `PadDeckView.swift`, `PianoStripView.swift` | The drawn pad grid and 88-key strip |
| `ScreenshotMode.swift` | Renders every screen from example content (see below) |

The look today: a dark, edge-to-edge window; a violet-to-pink accent gradient
(`Theme.accent` to `Theme.accentWarm`); translucent white surfaces on a near-black gradient;
rounded system type; content grouped in `Card`s; a pill-shaped tab bar.

The view files reach state through `ObservableObject`s from the core library (`AudioHub`,
`SongSession`, `RecordingSession`, `CoachSession`, `BridgeController`, `Teleprompter`,
`SplitterSession`). Views call methods on them; they do not hold logic. Keep it that way.

## Rules the interface code must follow

These are hard constraints, not style preferences. CI enforces the first two.

- **macOS 11 (Big Sur) is the minimum.** Only SwiftUI and AppKit as they shipped in macOS 11.
  That rules out, among others: `Canvas`, materials (`.ultraThinMaterial`), `foregroundStyle`,
  `.task`, `Table`, `MenuBarExtra`, `AsyncImage`, `.overlay(alignment:content:)`,
  `.background(alignment:content:)`, `NavigationStack`, `Grid`, `Layout`, `.symbolRenderingMode`,
  `.tint`, and SF Symbols newer than SF Symbols 2. Look a symbol's availability up before using
  it; a missing symbol draws as nothing.
- **Swift 5.5 syntax.** No `async`/`await`, no `if let x {` shorthand, no `any`, and `self.` is
  written out inside closures.
- **Apple frameworks only.** No packages, no bundled fonts unless the owner agrees.
- **The studio Mac has a 2880 x 1800 Retina display and runs macOS 14.8.3.** The window must
  stay usable at its 900 x 660 minimum.
- Do not connect objects by observing each other's `@Published` values; that caused an
  infinite-recursion crash once. See [architecture](ARCHITECTURE.md).
- No secrets in files, logs or documents.

Adding an app icon means: create an `.icns`, copy it into `Contents/Resources` in `build.sh`,
and add `CFBundleIconFile` to the `Info.plist` that `build.sh` writes. `sips` and `iconutil`
are on every Mac and need nothing installed.

## Build, test and see the result

```sh
swift test                                            # 139 unit tests, a few seconds
swift run StudioBridgeAI --screenshots docs/screenshots   # render all seven screens to PNG
./build.sh                                            # universal app in build/
```

**The screenshot command is the fastest way to see a visual change.** It renders every screen
off-screen from built-in example content in a couple of seconds, with no window, device,
network or Keychain involved. Read the PNG files to check the result. To change what a screen
shows in its picture, edit the example scene in `ScreenshotMode.swift`. Re-run it and commit
the pictures whenever the interface changes: the documentation uses them, and CI runs the same
command to catch a screen that crashes or renders empty.

`build.sh` calls the compiler directly for each architecture and joins the results, because
recent Xcode build systems refuse deployment targets below macOS 12. It signs with the
keychain's code signing identity when there is one, so that macOS keeps the app's Keychain and
microphone approvals from one build to the next; without one it signs ad-hoc and those
approvals are asked for again after every build.

CI (`.github/workflows/checks.yml`) runs on every push and pull request: unit tests, the build
with a check that both architectures target macOS 11.0, the screenshot run (pictures attached
as an artifact), and a check of the splitter's Python files.

## Deploying to the studio Mac and testing remotely

The studio Mac is the Intel MacBook Pro with the hardware attached. It is reached over the
home network by SSH with a key that is already installed; no password is needed and none
should ever be typed or stored.

| | |
| --- | --- |
| Host | `Humphreys@Audio-MacBook-Pro.local` |
| App location | `/Users/Shared/StudioBridge/StudioBridge AI.app` |
| Song folders | `~/Music/StudioBridge/Projects/<title>/` on that Mac |
| Settings | `~/Library/Application Support/StudioBridge AI/config.json` on that Mac |

Replace the app and start it (run from the repository root after `./build.sh`):

```sh
H=Humphreys@Audio-MacBook-Pro.local
ssh $H 'pkill -x StudioBridgeAI; sleep 1; rm -rf "/Users/Shared/StudioBridge/StudioBridge AI.app"'
tar -C build -cf - "StudioBridge AI.app" | ssh $H 'tar -C /Users/Shared/StudioBridge -xf - && open "/Users/Shared/StudioBridge/StudioBridge AI.app"'
ssh $H 'pgrep -x StudioBridgeAI >/dev/null && echo running'
```

Copying with `tar` over SSH avoids the quarantine flag, so the app opens without the
right-click step. The `rm -rf` targets only that one app bundle; look at the path before
running it.

What can and cannot be checked from here:

- **Can:** that the build is installed, its signature verifies, and the process is running;
  crash reports in `~/Library/Logs/DiagnosticReports` on that Mac; files the app wrote.
- **Cannot:** see its screen, hear it, or press its buttons. The owner looks, listens and
  reports back. Ask specific questions ("do the pads light when you press Listen?") and wait
  for the answer before recording something as verified.

Things to avoid on the studio Mac:

- **Do not run `python3` there.** It has no developer tools and the command pops up an install
  dialog in front of the owner.
- It has no Xcode. Build on the development Mac and copy the result.
- Do not start, stop or change anything else on it.

Record what was checked, where and when in the [verification log](STATUS.md). A passing test
run or a clean screenshot is not evidence that something looks or sounds right on the real
machine.

## Other repositories and services

- **This repository** (`gptkiosk/studiobridge-ai`, private) holds the app and the splitter
  service's source in `splitter/`.
- **The splitter service** runs on the Mac mini on the home network and does stem splitting
  and lyric timing. It has no interface. See [splitter](SPLITTER.md); its host record is in
  `gptkiosk/bamcio-macmini-ops`, `docs/LOCAL-SERVICES.md`.
- **The Bamcio documentation hub** (`gptkiosk/bamcio-infra`) lists this repository. Read
  `~/Bamcio-Workspace/AGENT-DOCUMENTATION-HANDOFF.md` before changing documentation that the
  hub links to. Visual changes inside the app do not need a hub change.
- **OpenRouter** provides the AI text and music models; the owner's key is in the studio Mac's
  Keychain. Music generation costs money per press. Do not trigger it for a visual test; the
  screenshot scene needs no service.

## State of the work

- `main` (`0de764c`) is the last version the owner used end to end.
- `feature/record-learn` (`91b55bb`) adds the Record and Learn tabs, pad drums, export and
  stable signing, and this document. It is pushed to GitHub but has no pull request, and has
  **not been tried by the owner on the hardware**. It is the build currently installed on the
  studio Mac.
- Decide with the owner whether visual work branches from `feature/record-learn` or waits for
  it to reach `main`. Two agents editing the same view files at once will conflict.

## Working agreements with the owner

- Commit or push only when asked. Merging is the owner's call.
- Ask before downloading or installing anything.
- Report plainly what was and was not verified, and by whom.
- The owner is not a programmer or a trained musician. Explain choices in everyday words, and
  judge the interface by whether a beginner would understand it without a manual.
