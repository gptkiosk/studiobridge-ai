<p align="center">
  <img src="Resources/AppIcon-1024.png" width="128" height="128" alt="StudioBridge AI app icon">
</p>

<h1 align="center">StudioBridge AI</h1>

<p align="center">
  <strong>A warm, beginner-friendly macOS studio console that unites real hardware instruments, Ableton Live, and AI songwriting in one calm workspace.</strong>
</p>

<p align="center">
  Universal macOS 11+ (Intel &amp; Apple Silicon) · Pure Swift &amp; SwiftUI · Open Source (MIT) · Zero third-party dependencies
</p>

![StudioBridge AI — Sing view with synchronized lyrics, singing guide, and Warm Analog Studio transport](docs/screenshots/practice.png)

---

## Why StudioBridge AI exists

Home studio gear is powerful, but jumping between a DAW, pad controller software, a mixer, lyric sheets, and AI tools can quickly get overwhelming — especially if you aren't a trained musician or sound engineer.

**StudioBridge AI** was built for a real home music setup to bubble up the best features of **Ableton Live 12 Intro**, **Maschine Mikro MK3**, a **Yamaha MG10XU mixer** (vocals and acoustic guitar via microphone), and a **Yamaha P-125 digital piano** into one intuitive, tactile macOS app. It lets you go from a song vibe to original chords, lyrics, guided drum &amp; piano practice, multi-take recording, and a finished exported song — without staring at a wall of technical menus.

---

## Six screens, one flow

| Tab | What you can do |
| --- | --- |
| **Create** | Pick a song whose feel you love and get a brand-new original song idea — title, tempo, key, chords, and lyrics. Generate a full song with a guide singer, split it into stems, and time the lyrics automatically. |
| **Learn** | Get AI-suggested drum parts for your Maschine pads and piano parts for your keyboard, starting simple and building up. Listen along or switch to **My turn** while the pads and 88-key strip light up in time at half, three-quarter, or full speed. Drop a drum pattern straight into your song with one click. |
| **Sing** | Large, stage-lit lyrics that follow the music, with a singing guide (melody notes and delivery cues) under each line. Dial the guide singer from **Full** to **Practice** to **Karaoke** and shift the song's key to fit your voice. |
| **Record** | Record vocals, acoustic guitar (via mic), piano, or built-in pad drums over your backing track, keep your favorite takes, dial in vocal polish and room sound, and export a finished **WAV** or **M4A** song. |
| **Mix** | Three-row stem deck (Backing, Bass/Drums/Loop, Vocals) with individual instrument switches, key shift, metronome with count-in, live mixer input meters, and drag-and-drop audio into Ableton Live. |
| **Hardware** | Interactive 4×4 Maschine Mikro MK3 pad deck (with pad-learn calibration), keyboard split and octave controls, Ableton Live virtual MIDI ports, live MIDI monitor, and an 88-key Yamaha P-125 guide strip. |

<p align="center">
  <img src="docs/screenshots/create.png" width="49%" alt="Create tab — reference song, original chords, and music generation">
  <img src="docs/screenshots/learn-drums.png" width="49%" alt="Learn tab (Drums) — step sequencer and lit Maschine pads">
  <img src="docs/screenshots/learn-piano.png" width="49%" alt="Learn tab (Piano) — hand readouts and lit 88-key Yamaha P-125 strip">
  <img src="docs/screenshots/record.png" width="49%" alt="Record tab — lyrics prompter, Yamaha mixer levels, takes, and export">
  <img src="docs/screenshots/mix.png" width="49%" alt="Mix tab — stem deck, instrument switches, metronome, and audio routing">
  <img src="docs/screenshots/hardware.png" width="49%" alt="Hardware tab — Maschine 4x4 pad deck, keyboard split, and Ableton ports">
</p>

> All screenshots above are rendered directly by the app itself (`swift run StudioBridgeAI --screenshots docs/screenshots`) so they always reflect the current build.

---

## Built around this studio setup

- **Mac:** Intel or Apple silicon, **macOS 11 (Big Sur) or later** (built to run smoothly on a Mid-2014 Intel MacBook Pro as well as modern Apple Silicon Macs)
- **DAW:** Ableton Live 12 Intro
- **Piano:** Yamaha P-125 over USB
- **Pads:** Native Instruments Maschine Mikro MK3 in MIDI mode
- **Mixer &amp; Mics:** Yamaha MG10XU USB mixer with microphones (vocals &amp; acoustic guitar)

Other class-compliant USB MIDI keyboards, pad controllers, and audio interfaces also work by adjusting the device name matches in `config.json`.

---

## External services &amp; privacy

| Purpose | Service | Cost |
| --- | --- | --- |
| Reference song lookup | Apple iTunes Search API | Free, no key required |
| Song ideas, lyrics, singing &amp; instrument coaching | [OpenRouter](https://openrouter.ai) text models | Free models available (`openrouter/free`) |
| Music generation | OpenRouter music models (Google Lyria 3) | Paid per song (~$0.04–$0.08) |
| Stem splitting &amp; automatic lyric timing | Local [splitter service](docs/SPLITTER.md) on your own network | Free |

- API keys are stored **only in your macOS Keychain** — never in plain-text config files.
- The macOS app uses **Apple frameworks only** with zero third-party Swift packages.

---

## Build, package (`.dmg`), and test

```sh
./build.sh                                                # Universal app bundle in build/StudioBridge AI.app (macOS 11+)
./package-dmg.sh                                          # Drag-to-Applications installer in build/StudioBridge-AI-0.1.0.dmg
swift test                                                # Run the StudioBridgeCore unit test suite
swift run StudioBridgeAI --screenshots docs/screenshots   # Re-render all seven documentation screenshots
```

The app is signed with your keychain's code-signing identity when available (otherwise ad-hoc) and is not notarized. When opening a downloaded copy on another Mac for the first time, right-click **StudioBridge AI.app** and choose **Open**. See [development](docs/DEVELOPMENT.md) for details.

---

## Documentation

- [User guide](docs/USER-GUIDE.md) — every tab, Ableton Live &amp; mixer setup, and costs
- [Architecture](docs/ARCHITECTURE.md) — module boundaries, threading, files on disk, and security
- [Splitter service](docs/SPLITTER.md) — installing and running the local stem &amp; lyric-timing service
- [Development](docs/DEVELOPMENT.md) — building, testing, CI, and macOS 11 / Swift 5.5 rules
- [Verification log](docs/STATUS.md) — dated record of what has been tested and where
- [Agent handoff](docs/AGENT-HANDOFF.md) — visual design guide and remote studio Mac deploy workflow

---

## Current status

All six screens (**Create**, **Learn**, **Sing**, **Record**, **Mix**, **Hardware**), the **Warm Analog Studio** redesign, custom app icon (`AppIcon.icns`), `.dmg` packaging, and 139 core unit tests are built and verified locally on macOS (`x86_64` + `arm64`, minimum macOS 11.0). The end-to-end chain from `main` has been run on the target Mid-2014 MacBook Pro; the newer **Learn** and **Record** tabs and the visual redesign have not yet been tested live on that studio hardware. See [docs/STATUS.md](docs/STATUS.md) for the full verification log.
