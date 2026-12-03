# Verification log

What has been built and, for each part, what was actually checked, on which machine and when.
Entries are dated records, not a description of the current release; see the [user guide](USER-GUIDE.md)
and [architecture](ARCHITECTURE.md) for how things work now. Tab names changed on 2026-12-02 from
Song / Lyrics / Karaoke / Hardware to Create / Practice / Mix / Hardware; older entries use the old names.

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
| 4 | "Inspired By" lookup, blueprint, lyrics, teleprompter | Implemented; search, sign-in and a real AI song idea confirmed on the Intel Mac |
| 5 | AI backing tracks, AI vocals, stem splitter | Splitter working end to end from the development Mac; music generation never run against the real service |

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

### What Phase 5 does so far

- **Make the music** (Song tab): three buttons that call OpenRouter's paid Lyria 3 models: a
  short instrumental clip (`google/lyria-3-clip-preview`), a full instrumental and a full song
  with AI vocals singing the current lyrics (`google/lyria-3-pro-preview`). Each press is
  charged to the user's OpenRouter credit. The audio is saved in the song's folder and loaded
  into the deck's backing-track slot.
- OpenRouter's documentation does not state what audio format Lyria returns. The reader accepts
  WAV, MP3, FLAC, Ogg and M4A by their first bytes and wraps anything else as 48 kHz stereo
  WAV on a guess. Every attempt appends a key-free record to `Generation log.txt` in the song's
  folder (status, sizes, first bytes) so a wrong guess can be corrected from a real response.
- **Singing guide** (Lyrics tab): for the chosen voice range (low, medium, high) the text model
  writes a short direction for every line, a guide melody in the song's key and overall advice.
  The play button beside a line plays its melody on the piano, or into Live if the piano is
  not connected. Saved as `Singing guide.json`.
- **Stronger lyric writing:** the model first writes "style notes" on how songs like the
  reference are written, then the song. The instructions ask for one concrete situation, sensory
  detail instead of stock phrases, genre-appropriate vocabulary, a hook line carrying the title,
  verses that advance the story and a steady rhyme scheme. An optional "about" field lets the
  user give the subject. "Write new lyrics" on the Lyrics tab redoes all the words while
  keeping the music, saving the old ones as `Lyrics (previous).txt`.
- **Line rewriting:** right-click a teleprompter line to rewrite it, make it rhyme with the line
  above, or simplify its words.

Checked on 2026-12-02: 99 unit tests using stand-in responses. The singing guide was confirmed
against a real model by the owner. **No music generation request has been sent to OpenRouter
yet**, so the Lyria request shape and audio format are unconfirmed, and the reworked lyric
prompt has not been judged on real output.

- **Make my karaoke song** (Song tab): one button that generates the full song with AI vocals
  and hands it straight to the splitter, so the deck ends up with backing, rhythm and a guide
  vocal that line up exactly. Tested with stand-ins for both services; never run for real.
- **Split song into parts** (Karaoke tab): sends the song in the Backing track row to a
  splitter service on the home network and fills the three deck rows with backing, rhythm
  (drums + bass) and vocals, so the vocal modes and pad 8 work on any song. "Also save each
  instrument" keeps vocals, drums, bass, guitar, piano and other as separate files with
  draggable badges for Ableton Live. Files go in a "<song> parts" folder beside the song, or
  under `Projects/Splits` for songs from elsewhere.
- **The splitter service** is `splitter/server.py`: Python standard library plus Demucs, run on
  the Apple silicon Mac mini as a login service. This is the one part of the project that is
  not Apple-frameworks-only and not cloud: the owner chose it over a paid service on
  2026-12-02. Its address is stored in config.json and its shared secret in the Keychain. The
  app's Info.plist allows plain HTTP to local-network hosts for this.

Splitter checked on 2026-12-02: the service split the 38-second test song in about 15 seconds
in both modes, and a split through the app's own client code (run on the development Mac)
produced three deck files and six instrument files and loaded the deck. The MacBook Pro can
reach the service and received its address and secret. **Not yet checked: pressing the button
in the app on the MacBook Pro, real music (the test song is synthetic, so separation quality
is unknown), and a full-length song.** The guitar and piano parts come from Demucs's six-stem
model, whose piano separation is documented upstream as its weakest.

Not built: conditioning music on a melody played on the P-125 (Lyria does not take audio
input).

Known from use: `openrouter/free` returned an empty answer for the owner on 2026-12-02; a
Nemotron free model picked from the list worked.

### Look, practice view and instrument layers (2026-12-02)

- **Tabs are now Create, Practice, Mix and Hardware** (previously Song, Lyrics, Karaoke,
  Hardware). Dark edge-to-edge window, accent-gradient primary buttons, pill tab bar.
- **Practice:** a transport bar (start over, back and forward 10 seconds, play, scrub, vocal
  level, key shift) above large lyrics. With a song in the deck the highlighted line follows the
  playback position, so rewinding or restarting moves the words too; clicking a line or section
  jumps the music there. By default lines are spread evenly from a "singing starts here" point.
  "Time the lines to the song" plays the song while the user taps Space at the start of each
  line; the result is saved as `Lyrics timing.json` and reused while the lines stay the same.
- **Automatic lyric timing:** the splitter service also runs a speech model (Whisper "small")
  on a vocal recording and returns each word with its time (`POST /align`, `splitter/align.py`).
  The app lines those words up with the lyric lines (`LyricAligner`), tolerating misheard words,
  ad-libs and repeated choruses, and refuses if under 40% of the lyric words are found. It runs
  by itself after a split when the lyrics have no timings, and from "Time automatically" on the
  Practice tab. Checked on the owner's real generated song on 2026-12-02: 78% of lyric words
  matched and all 24 lines got plausible, steadily increasing times; the service took about 21
  seconds for a three-minute vocal. Not yet checked by watching it against the music.
- **Lyric writing** now asks for mood and imagery first: pictures for the senses, no narration
  or explanation, feeling said sideways, images that recur. Verified only by prompt tests.
- **Instrument layers:** when a split kept every instrument, the Backing track row gets Other,
  Guitar and Piano switches and the rhythm row gets Drums and Bass. A row with layers plays
  them in place of its mixed file. Layers are not restored after the app restarts.
- **Hardware tab:** pads and keyboard are drawn after the real Maschine and P-125 (pale pads lit
  from the centre, red felt line, dots for scale notes).

The owner confirmed on 2026-12-02 that "Make my karaoke song" works end to end on the Intel Mac
with real services: the Lyria song sounded good and the deck filled with the three parts.

Checked: 111 unit tests and off-screen renders of all four tabs. Not yet seen on the Intel Mac:
the new look, the practice view following real playback, tap timing, and layer switching by ear.

Settings live in `~/Library/Application Support/StudioBridge AI/config.json`.

### Recording, parts, pad drums and export (2026-12-03)

- **Record tab:** parts (a vocal plus any number of instruments), takes per part with a
  one-bar run-up, newer takes replacing older ones where they overlap, per-part level and
  on/off, bringing in a finished audio file as a part.
- **Alignment:** a take is placed using the clock time of its first sample against the clock
  time playback started, less the delays the input and output devices report and the key
  shifter's delay. A Timing control shifts all recordings by hand.
- **Pad drums:** with a drum part chosen the pads play the General MIDI drum kit shipped with
  macOS and send nothing to Live; passes are stored as hits and rendered to audio, optionally
  pulled onto eighth or sixteenth notes.
- **Vocal polish:** equaliser, dynamics and plate reverb on vocal parts, the same chain live
  and in the export.
- **Export:** offline render of the audible mix (rows, instrument switches, key shift, guide
  singer setting, the user's parts, output limiter) to WAV or M4A in the song's `Finished`
  folder.

Checked on 2026-12-03 on the Mac mini: 129 unit tests (one skipped unless asked for); the
skipped one run by hand against the real audio output, covering parts playing through the
polish chain (including a one-channel file, which crashed the first version and was fixed), a
live key shift, and a drum pass recorded from the count-in with two hits 0.3 s apart read back
within 80 ms; a universal build with a macOS 11 minimum; off-screen renders of all five tabs.

**Not yet checked: anything on the Intel Mac.** In particular recording from the MG10XU has
never been run, so whether takes land in time with the music, how the polish sounds on a real
voice, and whether the mixer feeds playback back into the recording are all unknown. The pad
drums have not been played from the real Maschine.

### Learn tab and stable signing (2026-12-03)

- **Learn tab:** AI-suggested drum part (kit choice among six built-in kits, one-bar patterns,
  practice steps) and piano part (both hands per chord, right-hand rhythm). A step player shows
  the part on a pad picture, a step grid and the keyboard strip, and can play it through the
  kit or the piano at 50, 75 or 100% speed. A drum pattern can be laid under the whole song as
  a take. The Practice tab is now called Sing.
- **Pad lights:** the app sends note-on and note-off for the lit pads to the pad controller's
  own port. Whether the Maschine Mikro MK3 lights its pads from these in MIDI mode is unknown.
- **Signing:** `build.sh` signs with the keychain's code signing identity when there is one, so
  the app's signature no longer changes with every build. macOS ties Keychain access and the
  microphone permission to that signature.

Checked on 2026-12-03 on the Mac mini: 139 unit tests (one skipped unless asked for); the six
kit programs load from the system sound set and produce different snare sounds (two further
programs sounded identical to Standard and were left out); off-screen renders of all seven
screens; the signed build verifies on the Intel Mac and starts there.

**Not yet checked:** any AI drum or piano suggestion from a real model (the reading of answers
is tested against written examples only); the Learn tab on the Intel Mac; hearing the piano play
a suggested part; pad lights on the real Maschine; whether macOS now keeps the Keychain and
microphone permissions across builds (one more approval of each is expected first).

Not built: effects played from the pads over the mix; instrument sounds played from the P-125
keys inside the app.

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
