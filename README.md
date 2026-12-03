# StudioBridge AI

A macOS app that turns a small home studio into a place where someone with little music
experience can write, generate, practise, record and finish a song. It connects a digital piano, a pad
controller and a USB mixer to Ableton Live, and adds AI songwriting, music generation, vocal
splitting, a karaoke-style practice view, and recording of your own voice, instruments and
pad drums on top of the AI backing, mixed down to one finished file.

![Sing view: lyrics follow the music, with singing guidance under each line](docs/screenshots/practice.png)

## What it does

| | |
| --- | --- |
| **Create** | Pick a reference song for its feel, and get an original song idea: title, tempo, key, chords, lyrics. One button then generates the full song with a guide singer, splits it into parts and times the lyrics. |
| **Learn** | The AI suggests a drum kit and drum patterns for the pads, and a piano part for the song's chords, from very easy upward. The app plays them or just lights the pads and keys in time, at half, three-quarter or full speed. One button puts a drum pattern into the song. |
| **Sing** | Large lyrics that follow the music, with start-over, rewind and scrub controls. A singing guide adds a direction and a guide melody under each line. Turn the guide singer down or off as you improve. |
| **Record** | Record your voice and instruments over the song, section by section, and keep the best takes. Play a built-in drum kit from the pads. Bring in audio made elsewhere. A vocal polish and one button save the finished song as a WAV or M4A. |
| **Mix** | A deck with backing, rhythm and vocal rows, key shift, metronome, and switches for individual instruments. Split any song into parts. Drag files straight into Ableton Live. |
| **Hardware** | Keyboard split, a 4x4 pad deck that drives Ableton scenes and recording, a MIDI monitor, and a level meter for the mixer's microphones. |

<p>
<img src="docs/screenshots/create.png" width="49%" alt="Create tab">
<img src="docs/screenshots/learn-drums.png" width="49%" alt="Learn tab, drums">
<img src="docs/screenshots/learn-piano.png" width="49%" alt="Learn tab, piano">
<img src="docs/screenshots/record.png" width="49%" alt="Record tab">
<img src="docs/screenshots/mix.png" width="49%" alt="Mix tab">
<img src="docs/screenshots/hardware.png" width="49%" alt="Hardware tab">
</p>

The pictures are produced by the app itself from example content (`--screenshots`), so they
show the current build.

## Built around this setup

- **Mac:** Intel or Apple silicon, macOS 11 or later (developed for a Mid-2014 MacBook Pro)
- **DAW:** Ableton Live 12 Intro
- **Piano:** Yamaha P-125 over USB
- **Pads:** Native Instruments Maschine Mikro MK3 in MIDI mode
- **Mixer / audio interface:** Yamaha MG10XU with two microphones

Other class-compliant MIDI devices work by editing the device name matches in the settings file.

## What it needs from outside

| For | Service | Cost |
| --- | --- | --- |
| Song lookup | Apple's iTunes Search API | free, no key |
| Song ideas, lyrics, singing guide | [OpenRouter](https://openrouter.ai) text models | free models available |
| Music generation | OpenRouter's Google Lyria 3 models | paid per song |
| Splitting songs and timing lyrics | the [splitter service](docs/SPLITTER.md), run on a Mac on your own network | free |

Keys are stored in the macOS Keychain only. The app itself uses Apple frameworks and has no
third-party dependencies; the splitter service is a separate Python program.

## Build and run

```sh
./build.sh        # universal app in build/, runs on macOS 11 or later
swift test        # unit tests
```

The app is signed with the keychain's code signing identity when there is one (otherwise
ad-hoc) and is not notarized: downloaded to another Mac, open it the first time with
right-click, then Open. See [development](docs/DEVELOPMENT.md) for details.

## Documentation

- [User guide](docs/USER-GUIDE.md): each tab, Ableton and mixer setup, costs
- [Architecture](docs/ARCHITECTURE.md): how the pieces fit, threading, files on disk, security
- [Splitter service](docs/SPLITTER.md): installing and running the stem and timing service
- [Development](docs/DEVELOPMENT.md): building, testing, CI, code rules
- [Verification log](docs/STATUS.md): what has been checked, where and when
- [Agent handoff](docs/AGENT-HANDOFF.md): for an agent working on the interface, icon and look;
  includes deploying to and testing on the studio Mac

## Status

All five planned phases are built. The full chain (song idea, generated song, split, timed
lyrics, practice through the mixer with pads and piano connected) has been run on the target
MacBook Pro. Not yet tried: mapping the pads inside Ableton Live and dragging files into it,
and running on macOS 11 to 13. The Record and Learn tabs, pad drums and export are built and
unit tested but have not yet been used on that Mac. The [verification log](docs/STATUS.md) has
the detail.
