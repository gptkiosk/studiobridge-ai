# Development

## Build

```sh
./build.sh                 # universal (Intel + Apple silicon) app in build/, macOS 11 or later
NATIVE_ONLY=1 ./build.sh   # this Mac's architecture only
swift build                # quick compile while developing
```

`build.sh` compiles each architecture with `swiftc` for `macos11.0` and joins them with `lipo`.
It does not use `swift build`, because the build system in current Xcode will not target
anything older than macOS 12. The result is ad-hoc signed and not notarized.

Because of ad-hoc signing, macOS treats every build as a new app: it may ask again for
microphone permission and for access to the Keychain items.

## Test

```sh
swift test
```

The tests cover the core library: MIDI decoding, the keyboard splitter, pad mapping and
learning, deck gain maths, settings compatibility with older config files, song lookup and
ranking, blueprint and singing-guide parsing, the complete search-to-saved-song flow, OpenRouter
sign-in including a real listener on localhost, music generation, the splitter client, lyric
alignment, take joining and alignment arithmetic, drum hit timing and rendering, the offline
export (including a key shift, the vocal effects and both file formats), the recording session
against a real deck object, the coach (reading AI answers, the step player, putting a pattern into a song), and the links
between pads, deck and teleprompter. Network services and the Keychain
are replaced by stand-ins (`HTTPClient`, `SecretStore`), so the tests need neither.

They do not cover: the SwiftUI views, recording from a real input, real MIDI hardware, or the
real external services. One test plays parts and pad drums through the real audio output; it is
skipped unless asked for, because CI machines have no audio device:

```sh
STUDIOBRIDGE_LIVE=1 swift test --filter testLivePlaybackOfPartsAndDrums
```

## Screenshots and the layout check

```sh
swift run StudioBridgeAI --screenshots docs/screenshots
```

renders every tab with built-in example content and exits. It touches no config file, Keychain,
device or network. The pictures in the documentation come from this, and CI runs it to catch a
screen that crashes or renders empty. Re-run it and commit the result when the interface changes.

## Continuous integration

`.github/workflows/checks.yml` runs on every push and pull request, on a macOS runner:

1. `swift test`
2. `./build.sh`, then a check that both architectures are present and the minimum macOS version
   stamped into the app is 11.0. This guards a real regression: the build once came out
   requiring macOS 12 without any warning.
3. The screenshot run above; the pictures are attached to the run as an artifact.
4. A syntax check of the splitter's Python files.

## Code rules

- Must run on macOS 11: no `MenuBarExtra`, no SwiftUI or AppKit API newer than Big Sur.
- Written to compile with Swift 5.5: no `async`/`await`, no `if let x {` shorthand, no `any`.
- The app uses Apple frameworks only. The splitter service is the one exception and is a
  separate program.
- Network and file work never runs on the CoreMIDI or audio threads.
- Connect objects with callbacks, not by observing each other's `@Published` values (see
  [architecture](ARCHITECTURE.md)).
- Keys and secrets go in the Keychain, never in files or logs.
- A fix for a bug found in use gets a test that would have caught it.

## Trying a build on the studio Mac

Copy `build/StudioBridge AI.app` to the Mac and open it; the exact commands and what can be
checked remotely are in the [agent handoff](AGENT-HANDOFF.md). When a change touches hardware, audio
or a paid service, say in the [verification log](STATUS.md) what was checked and where; a
passing test run is not evidence that it sounds right.
