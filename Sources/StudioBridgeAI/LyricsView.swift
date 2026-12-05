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

    private var voiceOptions: [StudioDropdown<VoiceRange>.Option] {
        return VoiceRange.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
    }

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
                        StudioDivider()
                        lines
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    // MARK: Toolbar

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Button(action: { self.showEditor.toggle() }) {
                    HStack(spacing: 5) {
                        Image(systemName: "pencil")
                        Text(showEditor ? "Hide editor" : "Edit lyrics")
                    }
                }
                sectionPills
                Spacer(minLength: 0)
                StudioDropdown(
                    selection: Binding(get: { self.session.voice }, set: { self.session.setVoice($0) }),
                    options: voiceOptions
                )
                .frame(width: 138)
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
                            Text("Next line starts now").font(.system(size: 13, weight: .bold))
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
                HStack(spacing: 8) {
                    Image(systemName: prompter.hasTimings ? "checkmark.circle.fill" : "metronome")
                        .foregroundColor(prompter.hasTimings ? Theme.good : Theme.dim)
                    Text(prompter.hasTimings ? "Timed to song" : "Spread evenly")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Theme.dim)
                    Button(action: {
                        if let vocal = self.hub.files[StemKind.vocals.rawValue] ?? self.hub.files[StemKind.backing.rawValue] {
                            self.splitter.timeLyrics(vocals: vocal, lines: self.prompter.sheet.lines.map { $0.text })
                        }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "wand.and.stars")
                                .foregroundColor(Theme.accentGold)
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
                        Button("−0.5s") { self.prompter.nudgeTimings(by: -0.5) }
                            .help("Shift all lyric timings 0.5 seconds earlier")
                        Button("+0.5s") { self.prompter.nudgeTimings(by: 0.5) }
                            .help("Shift all lyric timings 0.5 seconds later")
                        Button("Clear") { self.prompter.clearTimings() }
                    } else {
                        Button("Singing starts here") { self.prompter.setStartOffset(self.hub.clock.position) }
                            .help("Marks where the first line comes in")
                        Button("−0.5s") { self.prompter.nudgeTimings(by: -0.5) }
                            .help("Shift lyrics 0.5 seconds earlier")
                        Button("+0.5s") { self.prompter.nudgeTimings(by: 0.5) }
                            .help("Shift lyrics 0.5 seconds later")
                        StudioStepper(
                            value: Binding(get: { self.prompter.beatsPerLine }, set: { self.prompter.setBeatsPerLine($0) }),
                            range: 1...32,
                            label: "\(prompter.beatsPerLine) beats/line"
                        )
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
                    StudioStepper(
                        value: Binding(get: { self.prompter.beatsPerLine }, set: { self.prompter.setBeatsPerLine($0) }),
                        range: 1...32,
                        label: "\(prompter.beatsPerLine) beats/line · \(hub.bpm) BPM"
                    )
                    Text("Load a song on the Mix tab to have the words follow the music.")
                        .font(.system(size: 11.5))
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
                    let active = self.isCurrent(section)
                    Button(action: { self.jump(to: section) }) {
                        Text(section.name)
                            .font(.system(size: 12, weight: active ? .bold : .semibold))
                            .foregroundColor(active ? Theme.inkOnAccent : Theme.dim)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(
                                Group {
                                    if active {
                                        Capsule().fill(Theme.warmBarGradient)
                                    } else {
                                        Capsule().fill(Theme.surfaceWell)
                                    }
                                }
                            )
                            .overlay(Capsule().stroke(active ? Color.clear : Theme.stroke, lineWidth: 1))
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
                VStack(spacing: 10) {
                    Image(systemName: "music.mic").font(.system(size: 36)).foregroundColor(Theme.accent.opacity(0.45))
                    Text("No lyrics yet").font(.system(size: 17, weight: .bold)).foregroundColor(Theme.ink)
                    Text("Create a song idea on the Create tab, or press Edit lyrics and type your own.")
                        .font(.system(size: 13))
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
                        .padding(.top, 18)
                        .padding(.bottom, 260)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: prompter.currentLine) { line in
                        guard let line = line else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(line, anchor: UnitPoint(x: 0.5, y: 0.35))
                        }
                    }
                }
            }
        }
    }

    private func row(_ line: LyricSheet.Line) -> some View {
        let isCurrent = prompter.currentLine == line.id
        let isPast = (prompter.currentLine ?? -1) > line.id
        return VStack(alignment: .leading, spacing: 6) {
            if prompter.sheet.sections[line.section].firstLine == line.id {
                Text(prompter.sheet.sections[line.section].name.uppercased())
                    .font(.system(size: 10.5, weight: .heavy))
                    .tracking(1.6)
                    .foregroundColor(Theme.accentGold)
                    .padding(.top, 10)
            }
            HStack(alignment: .center, spacing: 12) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(isCurrent ? Theme.accentGold : Color.clear)
                    .frame(width: 4)
                VStack(alignment: .leading, spacing: 5) {
                    // Fixed font size avoids vertical reflow choppiness during ScrollViewReader scrolling.
                    Text(line.text)
                        .font(.system(size: 26, weight: isCurrent ? .heavy : .semibold, design: .rounded))
                        .foregroundColor(isCurrent ? Theme.ink : (isPast ? Theme.faint : Theme.dim))
                        .shadow(color: isCurrent ? Theme.accent.opacity(0.35) : .clear, radius: 10)
                        .fixedSize(horizontal: false, vertical: true)
                    if isCurrent {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.surfaceWell)
                                Capsule()
                                    .fill(Theme.warmBarGradient)
                                    .frame(width: max(6, geo.size.width * CGFloat(min(max(self.prompter.lineProgress, 0), 1))))
                            }
                        }
                        .frame(height: 3.5)
                        .padding(.top, 1)
                    }
                    guidance(for: line, emphasised: isCurrent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isCurrent ? Theme.accent.opacity(0.11) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isCurrent ? Theme.accent.opacity(0.32) : Color.clear, lineWidth: 1)
            )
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
                        .foregroundColor(Theme.accentGold)
                        .help("Hear this line's guide melody")
                        Text(entry.noteNames)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.accentGold)
                    }
                    Text(entry.cue)
                        .font(.system(size: 13))
                        .italic()
                        .foregroundColor(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .opacity(emphasised ? 1 : 0.62)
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
                Text("Edit lyrics")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(Theme.ink)
                TextEditor(text: Binding(get: { self.session.lyrics }, set: { self.session.setLyrics($0) }))
                    .font(.system(size: 13))
                    .frame(maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
                StudioTextField(placeholder: "What is the song about? (optional)", text: $session.theme)
                Button("Write new lyrics") { self.session.writeNewLyrics() }
                    .disabled(session.isWorking || !session.hasKey || session.blueprint == nil)
                    .help("Replaces all the words, keeping the music. The old lyrics are saved beside the song.")
                Text("Start a section with a line like [Verse 1] or [Chorus]. Right-click a line on the right to have the AI rewrite it.")
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.faint)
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

    private var modeItems: [StudioSegmented<KaraokeMode>.Item] {
        return KaraokeMode.allCases.map { StudioSegmented.Item($0, $0.title) }
    }

    var body: some View {
        Card {
            HStack(spacing: 12) {
                Button(action: { self.hub.restart(playing: self.hub.isPlaying) }) {
                    Image(systemName: "backward.end.fill").font(.system(size: 13))
                }
                .buttonStyle(RoundButtonStyle(size: 36))
                .help("Start over")

                Button(action: { self.hub.skip(by: -10) }) {
                    Image(systemName: "gobackward.10").font(.system(size: 15))
                }
                .buttonStyle(RoundButtonStyle(size: 36))
                .help("Back 10 seconds (←)")

                Button(action: { self.hub.togglePlay() }) {
                    Image(systemName: hub.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 19))
                }
                .buttonStyle(RoundButtonStyle(size: 48, prominent: true))
                .disabled(!hub.canPlay)
                .help(hub.isPlaying ? "Pause (Space)" : "Play (Space)")

                Button(action: { self.hub.skip(by: 10) }) {
                    Image(systemName: "goforward.10").font(.system(size: 15))
                }
                .buttonStyle(RoundButtonStyle(size: 36))
                .help("Forward 10 seconds (→)")

                VStack(spacing: 3) {
                    StudioSlider(
                        value: Binding(get: { self.scrub ?? self.clock.position }, set: { self.scrub = $0 }),
                        range: 0...max(hub.duration, 1),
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
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(Theme.dim)
                }
                .disabled(hub.duration == 0)

                StudioSegmented(
                    selection: Binding(get: { self.hub.mode }, set: { self.hub.setMode($0) }),
                    items: modeItems
                )
                .frame(width: 240)
                .help("How loud the guide singer is")

                StudioStepper(
                    value: Binding(get: { self.hub.pitch }, set: { self.hub.setPitch($0) }),
                    range: -6...6,
                    label: "Key " + (hub.pitch == 0 ? "0" : (hub.pitch > 0 ? "+\(hub.pitch)" : "\(hub.pitch)"))
                )
                .help("Move the song's key up or down to suit your voice")
            }
        }
    }
}
