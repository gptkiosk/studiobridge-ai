# Architecture

## Shape

```
Sources/StudioBridgeCore/   everything except the user interface (unit tested)
Sources/StudioBridgeAI/     AppKit entry point, menu bar item, SwiftUI views
Tests/StudioBridgeCoreTests/
splitter/                   the optional stem and timing service (Python, runs on another Mac)
build.sh                    packages the .app
```

The app target is thin: views observe objects from the core library and call their methods.
Anything with behaviour worth testing lives in the core.

```
 Piano ──┐                                   ┌── "StudioBridge Keys"    ──► Ableton Live
 Pads  ──┴─► MIDIManager ─► KeyboardSplitter ┤
                         └► PadMapper ───────┴── "StudioBridge Control" ──► Ableton Live
                              │
                              ▼
                       BridgeController ◄──── links ────► AudioHub (deck) ──► mixer
                              ▲                               ▲
              SongSession ────┘                               │
              (lookup, song idea, lyrics, music) ─────────────┤ generated audio
              SplitterSession (split, lyric timing) ──────────┘ stems, instrument layers
              Teleprompter ◄── playback position, line timings
```

## Core objects

| Object | Job |
| --- | --- |
| `MIDIManager` | Owns the CoreMIDI client. Finds the piano and pads by port name, follows hot-plugging, publishes two virtual ports for Live. |
| `KeyboardSplitter` | Splits the piano into two zones on separate channels with octave shifts. Remembers where each sounding note was sent so its note-off always matches. |
| `PadMapper` | Turns whatever notes the hardware sends into fixed notes 36-51 on channel 16, and drops pad aftertouch. |
| `BridgeController` | Settings, pad actions, held keys, pad learning; wires the other objects together with `link(...)`. |
| `AudioHub` | The deck: three audio rows plus a metronome on `AVAudioEngine`, started on the same sample; key shift; output limiter; optional per-instrument layers; mic meter; the user's parts (which go round the key shifter); recording from the input with clock-time alignment. |
| `RecordingSession` | The user's own parts and their takes, per song; joins takes into one file per part, hands them to the deck, and runs the export. |
| `PartRenderer`, `TakeMath` | Join included takes (newer over older, faded joins), bring the level up, line the result up with the song. |
| `DrumKit` | The built-in drum kit (the General MIDI set shipped with macOS) played from the pads; turns recorded hits into audio. |
| `Mixdown`, `VocalChain` | Offline render of the audible mix to WAV or M4A; the vocal effects shared by the deck and the export. |
| `Coach`, `CoachSession` | AI-suggested drum and piano parts for the song (prompt, tolerant reading of the answer, saved per song) and a step player that lights pads and keys and optionally plays the part. |
| `SongSession` | Song lookup, OpenRouter sign-in, model list, song idea, lyric rewriting, singing guide, music generation, project files. |
| `SplitterSession` | Talks to the splitter service: split a song, time lyrics. |
| `Teleprompter` | Which lyric line is current, from playback position and line timings. |
| `LyricAligner` | Matches the words a speech model heard to the lyric lines to get each line's start time. |

## Threads

- **CoreMIDI thread:** `KeyboardSplitter.process` and `PadMapper.process` run here. Both are
  guarded by a lock and do no allocation-heavy or blocking work.
- **Audio threads:** only `AVAudioEngine` and the mic meter's tap, which records a peak value
  under a lock.
- **Main thread:** everything else, including all published state. Network and file work goes
  through `URLSession` and returns to the main thread.

Objects are connected with plain callbacks, not by observing each other's `@Published` values.
`@Published` announces a change before the new value is stored, so two objects observing each
other loop forever; an early build crashed that way.

## External services

| Service | Used for | Code |
| --- | --- | --- |
| `itunes.apple.com/search` | Song lookup, no key | `SongLookup` |
| `openrouter.ai/api/v1/chat/completions` | Song idea, lyrics, singing guide, rewrites | `OpenRouter`, `Songwriter`, `VocalCoach` |
| same endpoint, Lyria 3 models, streamed audio | Music generation | `MusicGenerator` |
| `openrouter.ai/auth` and `/api/v1/auth/keys` | Sign-in (OAuth with PKCE) | `OpenRouterSignIn` |
| `openrouter.ai/api/v1/models` | Model picker, no key | `ModelCatalog` |
| Splitter service on the local network | Stems, instrument parts, word timings | `StemSplitter`, `SplitterSession` |

All of them sit behind the `HTTPClient` protocol, and secrets behind `SecretStore`, so tests run
the complete flows against stand-ins without a network or the Keychain.

### Things learned about these services

- OpenRouter does not document the audio format Lyria returns. `MusicGenerator` recognises WAV,
  MP3, FLAC, Ogg and M4A by their first bytes and wraps anything else as 48 kHz stereo WAV. Each
  attempt appends a key-free record to `Generation log.txt` in the song's folder.
- Small free text models often return an empty or unparseable answer. `OpenRouter.ask` retries
  those up to twice and names the model in the error.
- Music and speech models also list "text" among their outputs and can show a zero per-token
  price; the model picker keeps text-only models.

## Security

- The OpenRouter key and the splitter secret are stored only in the macOS Keychain (service
  `com.bamcio.studiobridge`). They are never written to `config.json`, project folders or logs.
- Sign-in uses PKCE with a `state` value. The one-time code returns to a listener that accepts
  connections from the same Mac only, on a random port, for at most five minutes.
- The splitter service requires its shared secret on every request and compares it in constant
  time. It listens on the local network over plain HTTP, so it should stay on a trusted network.
- Reference songs are style references only: the prompts forbid quoting or imitating their
  lyrics, melody or exact chords.

## Compatibility constraints

- Runs on macOS 11: no `MenuBarExtra`, and no SwiftUI or AppKit API newer than Big Sur.
- Intended to compile with Swift 5.5: no `async`/`await`, no `if let x {` shorthand, no `any`.
  This has not been verified with an old compiler.
- `build.sh` calls `swiftc` directly because the build system in current Xcode refuses
  deployment targets below macOS 12, and for universal builds raises the minimum without saying
  so. CI checks the built app's minimum version.
