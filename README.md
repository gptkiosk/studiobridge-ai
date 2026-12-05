<p align="center">
  <img src="Resources/AppIcon-1024.png" width="128" height="128" alt="StudioBridge AI app icon">
</p>

<h1 align="center">StudioBridge AI</h1>

<p align="center">
  <strong>A personal custom macOS studio console uniting real hardware instruments, Ableton Live, local AI services, and BYOK songwriting — shared as MIT open source.</strong>
</p>

<p align="center">
  Personal Custom Studio Build · Universal macOS 11+ (Intel &amp; Apple Silicon) · Pure Swift &amp; SwiftUI · MIT License · BYOK
</p>

> [!NOTE]
> **Personal studio software — not a turnkey consumer app.** StudioBridge AI was built specifically around the developer's own home studio gear and local network (for example, heavy stem slicing and automatic lyric timing run on a dedicated **Mac mini M4** over LAN). It is shared under the MIT license as a creative engineering showcase and a hackable starting point. The **BYOK** (OpenRouter, Freesound.org) and **on-device** features (Voice-to-Stem, Guitar Tuner, multi-take recording, stem swapping) transfer cleanly — see [Porting to your own studio](#porting-to-your-own-studio) below if you want to adapt it to your own rig.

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

This app is tailored to one specific home studio rather than trying to be a universal DAW replacement:

- **Studio Mac:** Mid-2014 Intel MacBook Pro running **macOS 11 (Big Sur)+** (universal `x86_64` + `arm64` build also runs natively on Apple Silicon)
- **LAN Compute Node (Proprietary / Local Setup):** **Mac mini M4** on the local network running the companion `splitter/` service for heavy AI stem slicing (Demucs) and automatic lyric timing (Whisper)
- **DAW:** Ableton Live 12 Intro
- **Piano:** Yamaha P-125 over USB
- **Pads:** Native Instruments Maschine Mikro MK3 in MIDI mode
- **Mixer, Mics &amp; Guitar:** Yamaha MG10XU USB mixer (vocals on Ch 1–2, acoustic guitar transducer on Ch 3)

---

## Porting to your own studio

If you want to fork or adapt StudioBridge AI for your own music setup, here is what works right out of the box versus what you'll want to customize:

### 1. Transferable right away (BYOK &amp; 100% on-device)
- **OpenRouter (BYOK):** Open **Studio Settings** and add your own [OpenRouter](https://openrouter.ai) API key for songwriting, lyrics, vocal guides, and drum/piano coaching (free models available; optional paid Lyria 3 music generation).
- **Freesound.org (BYOK):** Add your own free [Freesound.org](https://freesound.org/apiv2/apply/) API key in **Studio Settings** to search and pull Creative Commons loops/stems directly into your Mix.
- **On-device studio tools (no server or key needed):** **Voice-to-Stem** (Beatbox → Drums &amp; Hum → Piano/Bass/Guitar/Synth + `.mid` export), **Live 6-String Guitar Tuner**, non-destructive **Stem Swapping**, `~/Documents/studiobridge-ai/stems/` archiving, multi-take recording, and **WAV/M4A** mixdown all run locally using built-in Apple frameworks.

### 2. Matching your own hardware
- **MIDI &amp; Audio devices:** Edit `pianoNameMatches`, `padsNameMatches`, and `mixerNameMatches` in `~/Library/Application Support/StudioBridge AI/config.json` (or defaults in `Sources/StudioBridgeCore/AppConfig.swift`) to match any class-compliant USB MIDI keyboard, pad controller, or audio interface.
- **Pad calibration:** Use **Rig → Learn Pads** to map any 16-pad MIDI controller in a few seconds.
- **Rig labels:** If your mixer channels or guitar input differ from the Yamaha MG10XU Port 3 layout, adjust the labels in `ConsoleView.swift` and `RecordView.swift`.

### 3. Optional: Stem slicing &amp; auto lyric timing
- Because AI stem separation and lyric alignment are compute-heavy, StudioBridge AI offloads them over LAN to the developer's **Mac mini M4** via the companion service in [`splitter/`](docs/SPLITTER.md).
- **Option A — Run your own local splitter:** Install the service from [docs/SPLITTER.md](docs/SPLITTER.md) on your own Apple Silicon Mac (or the same Mac if it's Apple Silicon) and point **Studio Settings → Splitter** at its address.
- **Option B — Use a hosted stem-splitting site:** Split your track on any hosted stem service (such as [Moises](https://moises.ai), [LALAL.AI](https://www.lalal.ai), [Fadr](https://fadr.com), or [BandLab Splitter](https://www.bandlab.com/splitter)), download the stems as a `.zip` or folder, and drop them straight into **2 Stems → Import / Browse Stems… → Import Pack** (StudioBridge auto-sorts Backing, Rhythm/Drums, and Vocals into the deck).
- **Option C — Skip stem slicing altogether:** Browse **Freesound.org** (BYOK), build custom drum beats &amp; melodies with **Voice-to-Stem**, and sync lyrics directly with **Tap them in** + `±0.5s` nudge.

---

## External services &amp; privacy

| Purpose | Service | Cost |
| --- | --- | --- |
| Reference song lookup | Apple iTunes Search API | Free, no key required |
| Song ideas, lyrics, singing &amp; instrument coaching | [OpenRouter](https://openrouter.ai) text models (BYOK) | Free models available (`openrouter/free`) |
| Music generation | OpenRouter music models (Google Lyria 3, BYOK) | Paid per song (~$0.04–$0.08) |
| Stem &amp; loop search | [Freesound.org](https://freesound.org) API v2 (BYOK) | Free API key |
| Stem splitting &amp; automatic lyric timing | Optional local [splitter service](docs/SPLITTER.md) on your own Mac/LAN | Free (self-hosted) |

- API keys are stored **only in your macOS Keychain** — never in plain-text config files.
- The macOS app uses **Apple frameworks only** with zero third-party Swift packages.

---

## Build, package (`.dmg`), and test

```sh
./build.sh                                                # Universal app bundle in build/StudioBridge AI.app (macOS 11+)
./package-dmg.sh                                          # Drag-to-Applications installer in build/StudioBridge-AI-0.1.0.dmg
swift test                                                # Run the StudioBridgeCore unit test suite (153 tests)
swift run StudioBridgeAI --screenshots docs/screenshots   # Re-render all 9 documentation screenshots
```

The app is signed with your keychain's code-signing identity when available (otherwise ad-hoc) and is not notarized. When opening a downloaded copy on another Mac for the first time, right-click **StudioBridge AI.app** and choose **Open**. See [development](docs/DEVELOPMENT.md) for details.

---

## Documentation

- [User guide](docs/USER-GUIDE.md) — every tab, Ableton Live &amp; mixer setup, and costs
- [Architecture](docs/ARCHITECTURE.md) — module boundaries, threading, files on disk, and security
- [Splitter service](docs/SPLITTER.md) — installing and running the optional local stem &amp; lyric-timing service
- [Development](docs/DEVELOPMENT.md) — building, testing, CI, and macOS 11 / Swift 5.5 rules
- [Verification log](docs/STATUS.md) — dated record of what has been tested and where
- [Agent handoff](docs/AGENT-HANDOFF.md) — visual design guide and remote studio Mac deploy workflow

---

## Current status

All six screens (**1 Create**, **2 Stems**, **3 Practice**, **4 Sing**, **5 Record**, **Rig**), **Voice-to-Stem**, **Stem Library &amp; Freesound.org**, **Acoustic Guitar (Port 3) + Live 6-String Tuner**, native macOS Full Screen, `.dmg` packaging, and **153 core unit tests** are built and verified locally (`x86_64` + `arm64`, minimum macOS 11.0) and deployed to the target Mid-2014 Intel MacBook Pro studio rig. See [docs/STATUS.md](docs/STATUS.md) for the full verification log.
