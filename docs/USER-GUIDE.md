# User guide

StudioBridge AI lives in the menu bar and opens a console window with four tabs. A typical
session moves left to right: **Create** a song, **Practice** singing it, adjust it in **Mix**,
with **Hardware** for the instruments.

## First-time setup

1. **Plug in** the piano (USB TO HOST), the pad controller and the mixer. The two indicators at
   the top right of the window turn green when the piano and pads are seen.
2. **Sign in to OpenRouter** on the Create tab. Your browser opens openrouter.ai; you approve a
   key there and it is saved in your Mac's Keychain. Pasting an existing key also works.
3. **Set up the splitter** (optional, needed for splitting songs and automatic lyric timing):
   see [Splitter service](SPLITTER.md), then enter its address and secret under the gear icon on
   the Mix tab.
4. **Set up Ableton Live**, below.

### Ableton Live

1. Start StudioBridge AI before Live.
2. In Live: Preferences, then Link, Tempo & MIDI.
3. For the input **StudioBridge Keys**, turn on **Track**.
4. For the input **StudioBridge Control**, turn on **Remote**.
5. Turn **Track** off for the piano's own port, otherwise Live hears every note twice.
6. Map the pads once: press Cmd-M in Live, click a control (a scene's launch button, Record, a
   track's arm button), then press the pad or click it in StudioBridge. Press Cmd-M again when
   finished.

Whatever notes the pad controller itself sends, Live always receives pads 1 to 16 as notes 36 to
51 on channel 16 of StudioBridge Control. With the keyboard split on, the left hand arrives on
channel 2 and the right hand on channel 1 of StudioBridge Keys.

### Mixer and microphones

- The mixer sends one stereo mix to the computer. The two meters on the Mix tab are mic 1 and
  mic 2 only if channel 1 is panned hard left and channel 2 hard right.
- Aim for singing peaks between -12 and -6 dB on the meter. Raise the channel's GAIN, not the
  speaker volume.
- Feedback is the speaker being picked up by the microphone. Set the gain with the speaker
  down, sing close to the mic, point the back of the mic at the speaker, or use headphones.

## Create

![Create tab](screenshots/create.png)

1. Type a song and artist and press **Find**. Choose the match, or "use exactly what I typed" if
   the song is not listed. The song is a style reference only.
2. Optionally say what your song should be **about**.
3. Choose a **model**. The picker lists OpenRouter's text models with a name filter; larger
   models write better lyrics.
4. Press **Create my song idea**. You get a title, tempo, key, style notes, a chord progression
   and lyrics. Tempo and key are applied to the metronome and the keyboard guide.

From there:

- **Play on piano / Play in Ableton** auditions the chords. **Chords.mid** can be dragged onto a
  MIDI track.
- **Make my karaoke song** generates the full song with an AI guide singer, splits it into
  backing, rhythm and vocals, loads the Mix tab and times the lyrics. This uses a paid model.
- The three smaller buttons make a short clip, a full instrumental or a full song without
  splitting.

Each song is saved in `~/Music/StudioBridge/Projects/<title>/`.

## Learn

![Learn tab, drums](screenshots/learn-drums.png)

The AI writes parts for you to learn, using the model chosen on the Create tab.

**Drums on the pads**

- **Suggest a part for this song** picks one of six built-in kits (Standard, Power, Electronic,
  808, Brush, Orchestral) and writes three or four one-bar patterns: an easy "Start here", a
  main groove, a chorus and a fill. You can change the kit yourself; it is the kit the song
  uses on the Record tab too.
- The grid shows one bar in sixteen steps, with the beats numbered. The pad picture shows which
  pads the pattern uses (bright) and flashes them when it is their turn.
- **Listen** plays the pattern. **My turn** only runs the lights, so you play it. Choose half,
  three-quarter or full speed.
- The pads play the kit whenever this screen is showing drums, so you can practise straight away.
- **Put this pattern in my song** repeats the bar under the whole song as a take in the Drums
  part. It follows the song's tempo setting from the first beat; if the generated music drifts
  from that, use the Timing control on the Record tab or record your own playing instead.
- The app also asks the Maschine to light its own pads. Whether they respond depends on the
  controller's MIDI settings and has not been confirmed on the real unit.

**Piano**

![Learn tab, piano](screenshots/learn-piano.png)

- **Suggest a part for this song** writes what each hand plays on every chord, with a rhythm
  for the right hand.
- **Listen on the piano** plays it on the P-125 itself while the keys light up on screen.
  **My turn** runs the lights only.
- When it feels good, add a Piano part on the Record tab and record your playing.

Lessons are saved with the song (`Coach.json`).

## Sing

![Sing tab](screenshots/practice.png)

- **Transport:** start over, back and forward ten seconds, play, scrub, the guide singer's level
  (Listen 100%, Practice 30%, Karaoke off) and the song's key.
- **Lyrics** follow the music. Click a line or a section name to jump there.
- **Timing the words:** "Time automatically" listens to the vocal and lines the lyrics up; it
  also runs by itself after a split. "Tap them in" plays the song while you press Space at the
  start of each line. Without either, lines are spread evenly from "Singing starts here".
- **How do I sing it?** adds a direction and a guide melody under every line for your voice
  range. The play button beside a line plays its melody on the piano.
- **Edit lyrics** opens the editor. "Write new lyrics" redoes all the words and keeps the music;
  right-click a line to rewrite just that one.

## Record

![Record tab](screenshots/record.png)

This is where your own performance goes on top of the song, and where the finished file is made.

- **Parts.** A song starts with one part, **My vocal**. "Add a part" adds Guitar, Piano, Bass,
  Strings, another instrument, or **Drums on the pads**. Click a part (or use "Record into") to
  choose which one the red button records.
- **Recording.** Press the red button. At the start of the song you get a one-bar count-in;
  anywhere else the music starts a bar early so you can come in on time. Press it again to stop.
  Whatever reaches the mixer is recorded, so a part can be a microphone, a guitar or the piano's
  sound. Wear headphones, or the speaker is recorded along with you.
- **Takes.** Each pass is a take. Ticked takes are in the song. To redo one section, move to
  just before it and record again: where takes overlap, the newer one is used, with a short
  fade at the joins. The play button beside a take plays the song from just before it; the bin
  moves it to the Trash.
- **Drums on the pads.** While a drum part is chosen, the Maschine pads play a built-in drum
  kit (kick, snare, hats, toms, cymbals, clap and percussion) and send nothing to Ableton.
  Record a pass the same way. "Tidy the timing" pulls each hit onto the nearest eighth or
  sixteenth note, or leaves it as played. Layer passes by recording different pads over
  different stretches.
- **Bring in an audio file** (the … menu on a part) uses a finished file for that part instead
  of takes, for example something exported from Ableton or Maschine. It should start where the
  song starts. The file is copied into the song's folder.
- **Levels.** Each part has its own volume and an on/off switch.
- **Guide singer:** Full, Quiet or Off. It switches to Off by itself after your first vocal take.
- **Vocal polish** shapes your voice's tone and evens out its level (Natural, Warm, Bright, or
  Off). **Room sound** adds reverb. Both apply to vocal parts only and are heard straight away.
- **Timing** shifts all your recordings a few milliseconds earlier or later if they sound late
  or early against the music.
- **Save finished song** mixes everything you can hear into one file in the song's `Finished`
  folder: the song's rows and instrument switches from the Mix tab, the key, the guide singer
  setting, and your parts. The metronome is left out. Nothing is overwritten; a second save
  gets a number.

Takes are kept in the song's `Takes` folder. Each part is also saved there as one file lined up
with the start of the song (`My vocal.wav`, `Guitar.wav`, `Drums.wav`), ready to drag into
Ableton Live.

### If the backing track ends up in your takes

Some mixers send the computer's playback back to the computer along with the microphones. If a
take contains the song even with headphones on, look for the switch beside the mixer's USB
playback channel (on the MG10XU it is marked TO MON / TO ST) and set it so playback goes to the
monitor and headphones only. This has not been checked on the real mixer yet.

## Mix

![Mix tab](screenshots/mix.png)

- Three rows: **Backing track**, **Bass / drums / loop**, **Vocals**. Drop an audio file on a row
  or use Choose. Each has mute, solo and volume.
- **Split song into parts** splits the song in the Backing track row and fills all three rows.
  With **Each instrument too**, switches for drums, bass, guitar, piano and the rest appear
  under the rows, and each instrument is saved as its own file to drag into Live.
- **Metronome** with tempo and an optional one-bar count-in.
- **Plays through** chooses the output; the mixer is used automatically when present.
- **Mic meter** shows the mixer's input level with a CLIP light. macOS asks for microphone
  permission the first time.

## Hardware

![Hardware tab](screenshots/hardware.png)

- **Pads:** the 4x4 deck, laid out like the controller. Pads 1 to 3 are transport, 5 to 7 arm
  the microphones and piano, 9 to 16 are song sections for Live's scenes. Pad 4 starts and
  stops the lyric scroll and pad 8 switches the guide singer off and on; those two stay inside
  the app. **Learn pads** records which note each pad sends if the layout ever differs.
- **Keyboard split:** split point, octave shift per hand, and the song's key.
- **Keyboard strip:** dots mark the notes of the song's key (the key note in pink), held keys
  are filled.

## What costs money

Only music generation: each press of a "Make the music" button is charged to your OpenRouter
credit (a few US cents at the time of writing; the button shows a guide price). Song ideas,
lyrics and the singing guide are free with a free model. Splitting and lyric timing run on your
own Mac.

## Where things are kept

| What | Where |
| --- | --- |
| Songs, generated audio, parts, timings | `~/Music/StudioBridge/Projects/` |
| Settings | `~/Library/Application Support/StudioBridge AI/config.json` |
| OpenRouter key and splitter secret | macOS Keychain, service `com.bamcio.studiobridge` |
