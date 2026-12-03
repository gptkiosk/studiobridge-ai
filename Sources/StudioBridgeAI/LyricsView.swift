import StudioBridgeCore
import SwiftUI

/// Practice: the words, large and moving with the music, with the music controls right there.
/// The lyric editor slides in from the side when wanted.
struct LyricsView: View {
    @ObservedObject var session: SongSession
    @ObservedObject var prompter: Teleprompter
    @ObservedObject var hub: AudioHub
    @ObservedObject var chords: ChordPlayer
    @ObservedObject var splitter: SplitterSession
    @State private var showEditor = false
    /// The line whose guide melody is playing.
    @State private var playingLine: Int?

    var body: some View {
        VStack(spacing: 12) {
            PracticeTransport(hub: hub, clock: hub.clock)
            HStack(alignment: .top, spacing: 12) {
                if showEditor {
                    editor
                        .frame(width: 300)
                }
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        toolbar
                        if let overall = session.guide?.overall, !overall.isEmpty {
                            Text(overall)
                                .font(.system(size: 12))
                                .foregroundColor(Theme.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        lines
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: { self.showEditor.toggle() }) {
                    HStack(spacing: 5) {
                        Image(systemName: "pencil")
                        Text(showEditor ? "Hide editor" : "Edit lyrics")
                    }
                }
                sectionPills
                Spacer(minLength: 0)
                Picker("", selection: Binding(get: { self.session.voice }, set: { self.session.setVoice($0) })) {
                    ForEach(VoiceRange.allCases, id: \.self) { range in
                        Text(range.title).tag(range)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                Button(session.guide == nil ? "How do I sing it?" : "Redo singing guide") {
                    self.session.createSingingGuide()
                }
                .disabled(session.isWorking || !session.hasKey || prompter.sheet.lines.isEmpty || session.blueprint == nil)
                .help("Adds a direction and a guide melody under every line")
                if session.isWorking { ProgressView().controlSize(.small) }
            }
            HStack(spacing: 10) {
                timingControls
                Spacer(minLength: 0)
                sessionStatus
            }
        }
    }

    /// How the words are matched to the music.
    private var timingControls: some View {
        Group {
            if prompter.isTapping {
                HStack(spacing: 10) {
                    Button(action: { self.prompter.tap(at: self.hub.clock.position) }) {
                        HStack(spacing: 6) {
                            Image(systemName: "hand.tap.fill")
                            Text("Next line starts now").font(.system(size: 13, weight: .semibold))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.space, modifiers: [])
                    Text("Tap (or press Space) as each line begins: \(prompter.tappedCount) of \(prompter.sheet.lines.count)")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.warn)
                    Button("Cancel") { self.prompter.cancelTapping() }
                }
            } else if hub.duration > 0 {
                HStack(spacing: 10) {
                    Image(systemName: prompter.hasTimings ? "checkmark.circle.fill" : "metronome")
                        .foregroundColor(prompter.hasTimings ? Theme.good : Theme.dim)
                    Text(prompter.hasTimings ? "Lines are timed to this song" : "Lines are spread evenly")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.dim)
                    Button(action: {
                        if let vocal = self.hub.files[StemKind.vocals.rawValue] ?? self.hub.files[StemKind.backing.rawValue] {
                            self.splitter.timeLyrics(vocals: vocal, lines: self.prompter.sheet.lines.map { $0.text })
                        }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "wand.and.stars")
                            Text(prompter.hasTimings ? "Retime automatically" : "Time automatically")
                        }
                    }
                    .disabled(prompter.sheet.lines.isEmpty || splitter.isWorking || !splitter.isConfigured)
                    .help("Listens to the vocal and lines the lyrics up with it. Works best after the song has been split.")
                    if splitter.isWorking { ProgressView().controlSize(.small) }
                    Button(prompter.hasTimings ? "Tap again" : "Tap them in") {
                        self.prompter.beginTapping()
                        self.hub.restart()
                    }
                    .disabled(prompter.sheet.lines.isEmpty)
                    .help("Plays the song from the start while you tap once at the beginning of each line")
                    if prompter.hasTimings {
                        Button("Clear") { self.prompter.clearTimings() }
                    } else {
                        Button("Singing starts here") { self.prompter.setStartOffset(self.hub.clock.position) }
                            .help("Marks where the first line comes in")
                        Stepper(value: Binding(get: { self.prompter.beatsPerLine }, set: { self.prompter.setBeatsPerLine($0) }), in: 1...32) {
                            Text("\(prompter.beatsPerLine) beats a line").font(.system(size: 12))
                        }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Button(action: { self.prompter.setScrolling(!self.prompter.isScrolling) }) {
                        HStack(spacing: 5) {
                            Image(systemName: prompter.isScrolling ? "pause.fill" : "play.fill")
                            Text(prompter.isScrolling ? "Stop scroll" : "Start scroll")
                        }
                    }
                    .disabled(prompter.sheet.lines.isEmpty)
                    .help("Pad 4 does the same")
                    Stepper(value: Binding(get: { self.prompter.beatsPerLine }, set: { self.prompter.setBeatsPerLine($0) }), in: 1...32) {
                        Text("\(prompter.beatsPerLine) beats a line at \(hub.bpm) BPM").font(.system(size: 12))
                    }
                    Text("Load a song on the Karaoke tab to have the words follow the music.")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.faint)
                }
            }
        }
    }

    /// The songwriting status, or the timing service's when the songwriter is quiet.
    private var sessionStatus: some View {
        switch session.status {
        case .idle:
            switch splitter.status {
            case .idle: return StatusText(kind: .idle, text: "")
            case let .working(text): return StatusText(kind: .working, text: text)
            case let .failed(text): return StatusText(kind: .failed, text: text)
            case let .done(text): return StatusText(kind: .done, text: text)
            }
        case let .working(text): return StatusText(kind: .working, text: text)
        case let .failed(text): return StatusText(kind: .failed, text: text)
        case let .done(text): return StatusText(kind: .done, text: text)
        }
    }

    private var sectionPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(prompter.sheet.sections) { section in
                    Button(action: { self.jump(to: section) }) {
                        Text(section.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(
                                Group {
                                    if self.isCurrent(section) {
                                        Capsule().fill(Theme.accentGradient)
                                    } else {
                                        Capsule().fill(Theme.surfaceRaised)
                                    }
                                }
                            )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(section.firstLine == nil)
                }
            }
        }
    }

    private func isCurrent(_ section: LyricSheet.SectionMark) -> Bool {
        guard let line = prompter.currentLine, prompter.sheet.lines.indices.contains(line) else { return false }
        return prompter.sheet.lines[line].section == section.id
    }

    /// Jumping to a section or line moves the music there too when a song is loaded.
    private func jump(to section: LyricSheet.SectionMark) {
        guard let line = section.firstLine else { return }
        jump(toLine: line)
    }

    private func jump(toLine id: Int) {
        guard !prompter.isTapping else { return }
        if hub.duration > 0, let time = prompter.startTime(ofLine: id) {
            hub.seek(to: time)
            prompter.follow(position: time)
        } else {
            prompter.jump(toLine: id)
        }
    }

    // MARK: Lines

    private var lines: some View {
        Group {
            if prompter.sheet.lines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.mic").font(.system(size: 34)).foregroundColor(Theme.faint)
                    Text("No lyrics yet").font(.system(size: 17, weight: .semibold))
                    Text("Create a song idea on the Song tab, or press Edit lyrics and type your own.")
                        .foregroundColor(Theme.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(prompter.sheet.lines) { line in
                                self.row(line)
                                    .id(line.id)
                            }
                        }
                        .padding(.top, 30)
                        .padding(.bottom, 260)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: prompter.currentLine) { line in
                        guard let line = line else { return }
                        withAnimation(.easeInOut(duration: 0.55)) {
                            proxy.scrollTo(line, anchor: UnitPoint(x: 0.5, y: 0.38))
                        }
                    }
                }
            }
        }
    }

    private func row(_ line: LyricSheet.Line) -> some View {
        let isCurrent = prompter.currentLine == line.id
        let isPast = (prompter.currentLine ?? -1) > line.id
        return VStack(alignment: .leading, spacing: 5) {
            if prompter.sheet.sections[line.section].firstLine == line.id {
                Text(prompter.sheet.sections[line.section].name.uppercased())
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1.5)
                    .foregroundColor(Theme.accent)
                    .padding(.top, 14)
            }
            Text(line.text)
                .font(.system(size: isCurrent ? 36 : 25, weight: isCurrent ? .heavy : .semibold, design: .rounded))
                .foregroundColor(isCurrent ? .white : (isPast ? Theme.faint : Theme.dim))
                .shadow(color: isCurrent ? Theme.accent.opacity(0.75) : .clear, radius: 14)
                .fixedSize(horizontal: false, vertical: true)
                .animation(.easeInOut(duration: 0.3), value: isCurrent)
            guidance(for: line, emphasised: isCurrent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { self.jump(toLine: line.id) }
        .contextMenu {
            ForEach(VocalCoach.Rewrite.allCases, id: \.self) { style in
                Button(style.title) { self.session.rewriteLine(line.id, style: style) }
            }
        }
    }

    private func guidance(for line: LyricSheet.Line, emphasised: Bool) -> some View {
        let entry = session.guide?.entry(for: line.text)
        return Group {
            if let entry = entry {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if !entry.notes.isEmpty {
                        Button(action: { self.playGuide(entry, line: line.id) }) {
                            Image(systemName: self.playingLine == line.id && self.chords.playingIndex != nil ? "stop.circle.fill" : "play.circle.fill")
                                .font(.system(size: 16))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .foregroundColor(Theme.accent)
                        .help("Hear this line's guide melody")
                        Text(entry.noteNames)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.accent)
                    }
                    Text(entry.cue)
                        .font(.system(size: 13))
                        .italic()
                        .foregroundColor(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .opacity(emphasised ? 1 : 0.6)
            }
        }
    }

    private func playGuide(_ entry: SingingGuide.Line, line: Int) {
        if playingLine == line && chords.playingIndex != nil {
            chords.stop()
            return
        }
        playingLine = line
        chords.play(melody: entry.notes, bpm: hub.bpm)
    }

    // MARK: Editor

    private var editor: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Edit lyrics").font(.headline)
                TextEditor(text: Binding(get: { self.session.lyrics }, set: { self.session.setLyrics($0) }))
                    .font(.system(size: 13))
                    .frame(maxHeight: .infinity)
                TextField("What is the song about? (optional)", text: $session.theme)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                Button("Write new lyrics") { self.session.writeNewLyrics() }
                    .disabled(session.isWorking || !session.hasKey || session.blueprint == nil)
                    .help("Replaces all the words, keeping the music. The old lyrics are saved beside the song.")
                Text("Start a section with a line like [Verse 1] or [Chorus]. Right-click a line on the right to have the AI rewrite it.")
                    .font(.caption)
                    .foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: .infinity)
        }
    }
}

/// Music controls for practising: start over, back, play, forward, scrubbing, vocal level and key.
struct PracticeTransport: View {
    @ObservedObject var hub: AudioHub
    @ObservedObject var clock: PlaybackClock
    @State private var scrub: Double?

    var body: some View {
        Card {
            HStack(spacing: 12) {
                Button(action: { self.hub.restart(playing: self.hub.isPlaying) }) {
                    Image(systemName: "backward.end.fill").font(.system(size: 14))
                }
                .buttonStyle(RoundButtonStyle())
                .help("Start over")
                Button(action: { self.hub.skip(by: -10) }) {
                    Image(systemName: "gobackward.10").font(.system(size: 16))
                }
                .buttonStyle(RoundButtonStyle())
                .help("Back 10 seconds")
                Button(action: { self.hub.togglePlay() }) {
                    Image(systemName: hub.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 20))
                }
                .buttonStyle(RoundButtonStyle(size: 52, prominent: true))
                .disabled(!hub.canPlay)
                .help(hub.isPlaying ? "Pause" : "Play")
                Button(action: { self.hub.skip(by: 10) }) {
                    Image(systemName: "goforward.10").font(.system(size: 16))
                }
                .buttonStyle(RoundButtonStyle())
                .help("Forward 10 seconds")

                VStack(spacing: 2) {
                    Slider(
                        value: Binding(get: { self.scrub ?? self.clock.position }, set: { self.scrub = $0 }),
                        in: 0...max(hub.duration, 1),
                        onEditingChanged: { editing in
                            if !editing, let target = self.scrub {
                                self.hub.seek(to: target)
                                self.scrub = nil
                            }
                        }
                    )
                    HStack {
                        Text(clock.countingIn ? "Count-in" : DeckMath.timeText(scrub ?? clock.position))
                        Spacer()
                        Text(DeckMath.timeText(hub.duration))
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Theme.dim)
                }
                .disabled(hub.duration == 0)

                Picker("", selection: Binding(get: { self.hub.mode }, set: { self.hub.setMode($0) })) {
                    ForEach(KaraokeMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(SegmentedPickerStyle())
                .labelsHidden()
                .frame(width: 230)
                .help("How loud the guide singer is")

                Stepper(value: Binding(get: { self.hub.pitch }, set: { self.hub.setPitch($0) }), in: -6...6) {
                    Text("Key " + (hub.pitch == 0 ? "0" : (hub.pitch > 0 ? "+\(hub.pitch)" : "\(hub.pitch)")))
                        .font(.system(size: 12, design: .monospaced))
                }
                .help("Move the song's key up or down to suit your voice")
            }
        }
    }
}
