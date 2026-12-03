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

## Practice

![Practice tab](screenshots/practice.png)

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
