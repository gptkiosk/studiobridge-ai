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

**StudioBridge AI** was built for a real home music setup to bubble up the best features of **Ableton Live 12 Intro**, **Maschine Mikro MK3**, a **Yamaha MG10XU mixer** (vocals on Ch 1–2 and acoustic guitar transducer on Ch 3), and a **Yamaha P-125 digital piano** into one intuitive, tactile macOS app. It lets you glide left-to-right from a song vibe to stems (including **Voice-to-Stem** beatboxing/humming), guided drum &amp; piano practice, smooth lyric tracking, live guitar tuning, multi-take recording, and a finished exported song — without staring at a wall of technical menus.

---

## Left-to-right song flow (never locked in)

Work naturally left-to-right from raw idea to exported song — or jump freely to any tab at any time (and hide the optional **Song Flow** guide bar with `×`).

| Tab | What you can do |
| --- | --- |
| **1 Create** | Pick a song whose feel you love and get a brand-new original song idea — title, tempo, key, chords, and lyrics. Generate a full song with a guide singer and move right into stems. |
| **2 Stems** | Split songs into Backing, Rhythm/Drums, and Vocals (plus per-instrument stems for Ableton), swap stems non-destructively as clickable chips, browse your `~/Documents/studiobridge-ai/stems/` library or **Freesound.org** (BYOK), or create custom drum beats &amp; melodies with **Voice to Stem**. |
| **3 Practice** | Get AI-suggested drum parts for your Maschine pads and piano parts for your keyboard, starting simple and building up. Listen along or switch to **My turn** while the pads and 88-key strip light up in time at half, three-quarter, or full speed. |
| **4 Sing** | Smoothly tracking stage-lit lyrics with a live progress bar under the active line, timing auto-sync / tap-in / `±0.5s` nudge, singing guide notes, **Listen / Practice / Karaoke** vocal levels, and key shift. |
| **5 Record** | Record vocals, **acoustic guitar transducer (Port 3)**, piano, or built-in pad drums over your backing track with live mixer levels and a **6-string Guitar Tuner**, pick your best takes, dial in vocal polish, and export **WAV** or **M4A**. |
| **Rig** | Interactive 4×4 Maschine Mikro MK3 pad deck (with pad-learn calibration), keyboard split &amp; octave controls, Studio Rig Overview (P-125, Maschine, Acoustic Guitar Port 3, MG10XU), live guitar tuner, and Ableton Live virtual MIDI ports. |

<p align="center">
  <img src="docs/screenshots/create.png" width="49%" alt="1 Create — reference song, original chords, and music generation">
  <img src="docs/screenshots/mix.png" width="49%" alt="2 Stems — non-destructive stem deck, instrument chips, Voice to Stem, and Stem Browser">
  <img src="docs/screenshots/voice-to-stem.png" width="49%" alt="Voice to Stem — beatbox to 6-drum groove or hum to piano, bass, guitar, and synth with MIDI export">
  <img src="docs/screenshots/stem-browser.png" width="49%" alt="Stem Browser — import stem packs, browse Documents/studiobridge-ai/stems, or search Freesound.org">
  <img src="docs/screenshots/learn-drums.png" width="49%" alt="3 Practice (Drums) — step sequencer and lit Maschine pads">
  <img src="docs/screenshots/learn-piano.png" width="49%" alt="3 Practice (Piano) — hand readouts and lit 88-key Yamaha P-125 strip">
  <img src="docs/screenshots/record.png" width="49%" alt="5 Record — lyrics prompter, Yamaha mixer levels, live Guitar Tuner, takes, and export">
  <img src="docs/screenshots/hardware.png" width="49%" alt="Rig — Maschine 4x4 pad deck, keyboard split, Acoustic Guitar Port 3, and Ableton ports">
</p>

> All 9 screenshots above are rendered directly by the app itself (`swift run StudioBridgeAI --screenshots docs/screenshots`) so they always reflect the current build.

---

## Built around this studio setup

- **Mac:** Intel or Apple silicon, **macOS 11 (Big Sur) or later** (built to run smoothly on a Mid-2014 Intel MacBook Pro as well as modern Apple Silicon Macs)
- **DAW:** Ableton Live 12 Intro
- **Piano:** Yamaha P-125 over USB
- **Pads:** Native Instruments Maschine Mikro MK3 in MIDI mode
- **Mixer, Mics &amp; Guitar:** Yamaha MG10XU USB mixer (vocals on Ch 1–2, acoustic guitar transducer on Ch 3)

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
