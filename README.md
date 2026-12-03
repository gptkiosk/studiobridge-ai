# StudioBridge AI

A macOS companion app that connects a small home studio (Yamaha P-125, Maschine Mikro MK3,
Yamaha MG10XU, Ableton Live Intro) to one simple console for songwriting, karaoke practice and
live performance.

- **Target Mac:** MacBook Pro (Mid 2014, Intel), currently on macOS 14; minimum macOS 11
- **Builds as:** universal app (Intel + Apple silicon), no third-party dependencies
- **Bundle identifier:** `com.bamcio.studiobridge`

## Status (2026-12-02)

| Phase | What | State |
| --- | --- | --- |
| 1 | Menu bar app, console window, CoreMIDI engine | Implemented; pads verified on the Intel Mac, piano untested |
| 2 | P-125 keyboard splitter, Mikro MK3 pad deck | Implemented; pads verified on the Intel Mac, piano untested |
| 3 | 4-stem karaoke deck, pitch shift, MG10XU meter | Implemented; engine runs on the Intel Mac through the mixer, nobody has listened yet |
| 4 | "Inspired By" lookup, blueprint, lyrics, teleprompter | Implemented; song search verified live, the AI call has never been made with a real key |
| 5 | AI backing tracks, AI vocals, vocal remover | Not started; OpenRouter chosen, stem-split provider open |

Checked on the MacBook Pro (MacBookPro11,2, i7-4770HQ) over SSH on 2026-12-02. It runs
**macOS 14.8.3**, not Big Sur:

- The universal build made on the Apple silicon Mac starts and stays running on Intel.
- **StudioBridge Keys** and **StudioBridge Control** appear as MIDI sources.
- Real pad presses on the Maschine Mikro MK3 arrive and are forwarded unchanged to
  **StudioBridge Control**.
- The pads sent notes 14, 15, 18, 20 and 21 on channel 1, **not 36-51** as the original plan
  assumed, and each press also sends a stream of polyphonic aftertouch. Phase 2 therefore needs
  a learnable pad map and must drop aftertouch before it reaches Live. The full 16-pad layout
  has not been mapped.
- The P-125 was not connected, so it is untested. The MG10XU shows up as audio device `MG-XU`.
- The app was opened in the logged-in session from `/Users/Shared/StudioBridge/`; nobody has
  yet confirmed what the window looks like there.

Still untested anywhere: macOS 11, 12 and 13.

### What Phases 1 and 2 do

- Shows a menu bar item and a console window that can float above Ableton Live.
- Finds the piano (port name contains `Digital Piano`, `P-125` or `P125`) and the pad controller
  (`Maschine Mikro`), and follows USB plugging and unplugging.
- Publishes two virtual MIDI ports for Live: **StudioBridge Keys** and **StudioBridge Control**.
- **Keyboard split:** keys below the split point (default C3) go out on channel 2, the rest on
  channel 1, each with its own octave shift of -2 to +2. Pedals reach both zones. A note always
  ends on the channel and pitch it started on, even if settings change while it is held.
- **Pad deck:** pads 1-16 are sent to Live as notes 36-51 on channel 16, whatever notes the
  hardware itself sends. Pad aftertouch is dropped. Pad 4 (lyrics scroll) and pad 8 (vocal mute)
  are handled inside the app and not sent to Live; nothing consumes them until Phases 3 and 4.
- **Learn pads:** press pads 1 to 16 once and the app records which note each one sends. The default
  is notes 12-27, which is what the real Mikro MK3 produced when learned on 2026-12-02.
- **Keyboard strip:** 88 keys with the song key's scale notes lit, held keys filled, and the
  split point marked.
- Sends "all notes off" to Live if a device is unplugged.

Learn pads was run on the real Maschine and reported working by the owner. Not yet checked
for Phase 2: anything with the real P-125,
and the MIDI mapping inside Live (including whether Live's "exclusive arm" applies to the mic
and piano arm pads; the app only mirrors which arm pad was pressed last).

### What Phase 3 does (Karaoke tab)

- **Three audio slots** (backing track, bass/drums/loop, vocals) plus a generated metronome.
  Drop a WAV, AIFF, MP3 or M4A on a slot, or use Choose. All slots start on the same sample.
- **Vocal modes:** Listen (100%), Practice (30%), Karaoke (0%). Pad 8 switches between Karaoke
  and whichever of the other two was last in use; the change is immediate.
- **Key shift** of -6 to +6 semitones without changing speed, applied to the three audio slots
  and not to the metronome. At "original" the shifter is bypassed.
- Mute, solo and volume per slot; play, pause, stop and seek.
- A peak limiter on the deck's output, so stems that add up to more than full scale are turned
  down for that moment instead of distorting.
- **Metronome** with BPM and an optional one-bar count-in.
- **Drag out:** drag a loaded file's badge onto an Ableton Live track.
- **Output device:** the mixer (`MG-XU`) when present, otherwise the system default; selectable.
- **Mic meter:** left and right input peaks from the mixer with a CLIP light above -0.5 dBFS.
  It is off until switched on, and macOS asks for microphone permission the first time. Because
  the app is ad-hoc signed, macOS may ask again after each new build.

Checked on 2026-12-02: 47 unit tests; a scripted run of the engine (play, pause, seek, end of
song, count-in, tempo change, key shift) on the Apple silicon Mac and on the Intel Mac, where
it picked `MG-XU` for output. Those runs confirm timing and state, not sound.

Heard on the Intel Mac by the owner on 2026-12-02: playback, the three vocal modes, pad 8, key
shift and the metronome all work. The P-125 lights the on-screen keys, and the mic meter
tracks the mixer (about -51 dBFS idle, shown as empty). A gravelly vocal in that session was
the three test files summing to 1.6 times full scale; the limiter was added in response and
has been checked offline but not yet heard.

Not yet checked: dragging a badge into Live, the keyboard split's output channels with the
real piano, pad mapping inside Live, and whether the meter refreshes 25 times a second.

The MG10XU sends one stereo pair over USB. The two meters are mic 1 and mic 2 only if channel 1
is panned hard left and channel 2 hard right on the mixer.

### What Phase 4 does (Song and Lyrics tabs)

- **Song search** through Apple's keyless iTunes Search API (`https://itunes.apple.com/search`).
  Results are re-ranked so the original recording comes before karaoke and cover versions.
- **Song idea:** the chosen song's title, artist, genre and year are sent to an OpenRouter text
  model, which returns an original title, tempo, key, groove description, a playable chord
  progression, starter lyrics in sections and a backing-track description. The instructions
  forbid quoting or imitating the reference's lyrics, melody or exact chords.
- **Sign in with OpenRouter:** opens openrouter.ai in the browser (OAuth with PKCE). The user
  signs in there and approves a key; the browser returns a one-time code to a listener that
  accepts connections from this Mac only, on a random port, for at most five minutes, and the
  app exchanges the code for the key. Unit-tested, including the local listener; confirmed
  working against the real OpenRouter sign-in by the owner on 2026-12-02.
- **Key storage:** the key (from sign-in, or pasted) is kept in the macOS Keychain
  (service `com.bamcio.studiobridge`). It is never written to config.json or a project folder.
  Because the app is ad-hoc signed, macOS may ask to allow Keychain access after each new build.
- **Model:** `openrouter/free` by default, which lets OpenRouter choose a free model. A picker
  lists OpenRouter's text models (loaded from its public list, no key needed) with a name
  filter and a "Free only" switch.
- An empty or unreadable AI answer is retried up to twice; if it still fails, the message names
  the model that answered so it can be avoided.
- A new song idea sets the metronome tempo and the keyboard's scale guide.
- **Chords:** play them on the piano's own speakers or into Live, and drag `Chords.mid` onto a
  MIDI track.
- **Projects:** each idea is saved to `~/Music/StudioBridge/Projects/<title>/` as
  `blueprint.json`, `Chords.mid` and `Lyrics.txt`, and the last one reopens at launch.
- **Lyrics tab:** an editor and a large teleprompter with section buttons. Auto-scroll moves one
  line every N beats at the current tempo; pad 4 starts and stops it. The scroll follows the
  tempo, not the audio: it is not aligned to where the singer actually is in a recording.

Checked on 2026-12-02: 77 unit tests, including the whole search-to-saved-project flow against
a stand-in server, and one live song search through the app's own network code.

Not yet checked: any real OpenRouter request (no key has been entered), the quality of what a
free model returns, chord playback on the real piano and into Live, and dragging `Chords.mid`
into Live. The lyric rewrite tools from the original plan (rewrite rhyme, change flow) are not
built.

Settings live in `~/Library/Application Support/StudioBridge AI/config.json`.

## AI backend

Decided 2026-12-02: all AI runs on cloud APIs, through **OpenRouter** wherever it has a suitable
model, with the user's key kept in the Keychain. No local model and no home server.

| Feature | Provider | Notes |
| --- | --- | --- |
| Blueprint, lyrics, chords | OpenRouter text model | Model not chosen; free variants exist but their limits were not checked |
| Backing track | OpenRouter `google/lyria-3-clip-preview` | Listed at $0.04 per 30-second clip |
| Full song with sung vocals | OpenRouter `google/lyria-3-pro-preview` | Listed at $0.08 per song; replaces the separate "AI singer" |
| Vocal removal (stem split) | **Not on OpenRouter** | Needs a second provider; none chosen |

Checked on 2026-12-02 against OpenRouter's public model list: the two Lyria models and two
OpenAI speech models are the only ones with audio output. No call has been made with a key yet.

Known gaps against the original plan:

- Lyria takes text and images, not audio, so a melody played on the P-125 cannot be sent as
  sound. It can be described in the prompt (key, tempo, note names) instead.
- Lyria audio arrives as streamed base64 chunks that have to be joined before decoding.
- Both Lyria models are previews; price and availability may change.

Each audio feature still sits behind a small protocol with a configurable endpoint and key, so
the stem-split provider (and any replacement) can be swapped without touching the rest.

## Build

```sh
./build.sh                 # universal app in build/, runs on macOS 11 or later
NATIVE_ONLY=1 ./build.sh   # this Mac's architecture only
swift test                 # unit tests
```

`build.sh` calls the Swift compiler directly. The build system in current Xcode versions will not
target anything older than macOS 12 and, for universal builds, raises the minimum version without
saying so; the compiler itself still targets macOS 11.

The app is ad-hoc signed and not notarized. After copying it to another Mac, open it the first
time with right-click, then Open.

The package uses Swift tools version 5.5 so that it can also be built on the MacBook Pro itself
with Xcode 13. That has not been tried yet.

## Set up Ableton Live

1. Start StudioBridge AI before Live.
2. In Live: Preferences, then Link, Tempo & MIDI.
3. Under MIDI Ports, for the input **StudioBridge Keys** turn on **Track**.
4. For the input **StudioBridge Control** turn on **Remote**.
5. Map the pads once: press Cmd-M in Live, click a control (a scene's launch button, Record,
   a track's arm button), then press the pad or click it in StudioBridge. Press Cmd-M again
   when finished.
6. Turn **Track** off for the piano's own port (`Digital Piano`), otherwise Live hears every
   note twice.

## Layout

```
Sources/StudioBridgeCore/   MIDI engine, keyboard splitter, pad mapper, settings (unit tested)
Sources/StudioBridgeAI/     AppKit entry point, menu bar item, SwiftUI console
Tests/StudioBridgeCoreTests/
build.sh                    packages the .app
```

## Code rules

- Must run on macOS 11: no `MenuBarExtra`, no SwiftUI or AppKit API newer than Big Sur.
- Must compile with Swift 5.5: no `async`/`await`, no `if let x {` shorthand, no `any`.
- Apple frameworks only.
- Network and file work never runs on the CoreMIDI or audio threads.
