import AVFoundation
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
    var songKey: MusicalKey = MusicalKey()
    @State private var showEditor = false
    /// The line whose guide melody is playing.
    @State private var playingLine: Int?
    /// Line-by-line vocal mastery trainer state.
    @State private var trainerEnabled = false
    @State private var trainerLineID: Int = 0
    @State private var trainerPhase: LineTrainerPhase = .idle
    @State private var callAndResponse = true
    @State private var savedModeBeforeTrainer: KaraokeMode?
    @State private var scorer = LinePitchScorer(masteryThreshold: 78)
    @State private var progress = LineTrainerProgress()
    @State private var trainerToken: Int = 0
    @State private var trainerBanner: String = ""

    private var voiceOptions: [StudioDropdown<VoiceRange>.Option] {
        return VoiceRange.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
    }

    private var liveTuneOptions: [StudioDropdown<VocalTuneStyle>.Option] {
        return VocalTuneStyle.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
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
                        if trainerEnabled && !prompter.sheet.lines.isEmpty {
                            lineTrainerCard
                            StudioDivider()
                        }
                        lines
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .onReceive(hub.clock.$position) { pos in
            self.handleTrainerTick(position: pos)
        }
        .onReceive(hub.levels.$tuner) { reading in
            self.handleTrainerPitch(reading)
        }
        .onDisappear {
            self.stopLineLoop()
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
                Button(action: { self.toggleTrainer() }) {
                    HStack(spacing: 5) {
                        Image(systemName: "repeat")
                            .foregroundColor(trainerEnabled ? Theme.inkOnAccent : Theme.accentGold)
                        Text("Line Trainer")
                            .font(.system(size: 12, weight: trainerEnabled ? .bold : .semibold))
                    }
                    .foregroundColor(trainerEnabled ? Theme.inkOnAccent : Theme.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        Group {
                            if trainerEnabled {
                                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous).fill(Theme.accentGradient)
                            } else {
                                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous).fill(Theme.surfaceRaised)
                            }
                        }
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                            .stroke(trainerEnabled ? Color.clear : Theme.strokeStrong, lineWidth: 1)
                    )
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(prompter.sheet.lines.isEmpty)
                .help("Practice one lyric line at a time with the guide singer (Call & Response) and live pitch feedback")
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
                HStack(spacing: 6) {
                    StudioCheckbox(
                        title: "Live Voice FX",
                        isOn: Binding(get: { self.hub.liveVoiceFXOn }, set: { self.hub.setLiveVoiceFX(on: $0) })
                    )
                    .help("Live Karaoke Auto-Tune + Vocal Polish on your mic (use headphones to avoid feedback)")
                    StudioDropdown(
                        selection: Binding(get: { self.hub.liveVoiceTune }, set: { self.hub.setLiveVoiceTune($0) }),
                        options: liveTuneOptions
                    )
                    .frame(width: 106)
                    .help("Live pitch-correction strength, automatically matched to the song's active key")
                }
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
        if trainerEnabled {
            selectTrainerLine(id)
            return
        }
        if hub.duration > 0, let time = prompter.startTime(ofLine: id) {
            hub.seek(to: time)
            prompter.follow(position: time)
        } else {
            prompter.jump(toLine: id)
        }
    }

    // MARK: Line-by-Line Vocal Mastery Trainer

    private var isTrainerRunning: Bool {
        return trainerPhase != .idle
    }

    private var activeKaraokeKey: MusicalKey {
        return MusicalKey(root: songKey.root + hub.pitch, scale: songKey.scale)
    }

    private var lineTrainerCard: some View {
        let all = prompter.sheet.lines
        let idx = min(max(trainerLineID, 0), max(0, all.count - 1))
        let line = all[idx]
        let sectionName = prompter.sheet.sections.indices.contains(line.section) ? prompter.sheet.sections[line.section].name : ""
        let entry = session.guide?.entry(for: line.text)
        let hasAudio = hub.duration > 0
        let masteredCount = progress.masteredLines.filter { $0 < all.count }.count

        return VStack(alignment: .leading, spacing: 10) {
            // Mastery progression strip across all lines of the song
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text("LINE \(idx + 1) OF \(all.count)\(sectionName.isEmpty ? "" : " · " + sectionName.uppercased())")
                        .font(.system(size: 10.5, weight: .heavy))
                        .tracking(1.2)
                        .foregroundColor(Theme.accentGold)

                    phaseBadge

                    Spacer(minLength: 4)

                    Text("\(masteredCount)/\(all.count) mastered")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(masteredCount == all.count && !all.isEmpty ? Theme.good : Theme.dim)

                    Button(action: { self.selectTrainerLine(max(0, idx - 1)) }) {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                            Text("Prev")
                        }
                    }
                    .disabled(idx <= 0)

                    Button(action: { self.selectTrainerLine(min(all.count - 1, idx + 1)) }) {
                        HStack(spacing: 3) {
                            Text("Next")
                            Image(systemName: "chevron.right")
                        }
                    }
                    .disabled(idx >= all.count - 1)
                }

                // Visual per-line mastery pills
                HStack(spacing: 3) {
                    ForEach(0..<all.count, id: \.self) { i in
                        let isMastered = self.progress.masteredLines.contains(i)
                        let isCurrent = (i == idx)
                        Button(action: { self.selectTrainerLine(i) }) {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(isMastered ? Theme.good : (isCurrent ? Theme.accentGold : Theme.surface))
                                .frame(height: isCurrent ? 7 : 5)
                        }
                        .buttonStyle(PlainButtonStyle())
                        .help("Line \(i + 1)\(isMastered ? " (Mastered)" : "")")
                    }
                }
            }

            HStack(alignment: .center, spacing: 12) {
                Text(line.text)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundColor(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if case let .countIn(beat) = trainerPhase {
                    HStack(spacing: 6) {
                        ForEach(1...4, id: \.self) { b in
                            Text("\(b)")
                                .font(.system(size: 13, weight: .heavy, design: .monospaced))
                                .foregroundColor(b == beat ? Theme.inkOnAccent : Theme.dim)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(b == beat ? Theme.accentGold : Theme.surface))
                                .overlay(Circle().stroke(b <= beat ? Theme.accentGold : Theme.stroke, lineWidth: 1.5))
                        }
                    }
                } else if trainerPhase == .userSing {
                    HStack(spacing: 5) {
                        Text("Pitch:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.dim)
                        Text(scorer.hasEnoughVoice ? "\(scorer.score)%" : "Listening…")
                            .font(.system(size: 14, weight: .heavy, design: .monospaced))
                            .foregroundColor(scorer.isMastered ? Theme.good : Theme.accentGold)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.surface))
                    .overlay(Capsule().stroke(scorer.isMastered ? Theme.good.opacity(0.6) : Theme.stroke, lineWidth: 1))
                } else if case let .review(score, mastered, hadVoice) = trainerPhase {
                    HStack(spacing: 6) {
                        Image(systemName: mastered ? "checkmark.circle.fill" : "arrow.clockwise.circle.fill")
                            .foregroundColor(mastered ? Theme.good : Theme.warn)
                        Text(mastered
                             ? "\(score)% — Mastered!"
                             : (hadVoice ? "\(score)% — Try again" : "No voice heard — try again"))
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(mastered ? Theme.good : Theme.warn)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill((mastered ? Theme.good : Theme.warn).opacity(0.15)))
                } else if let best = progress.bestScores[idx] {
                    Text(progress.masteredLines.contains(idx) ? "Best \(best)% ✓" : "Best \(best)%")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(progress.masteredLines.contains(idx) ? Theme.good : Theme.dim)
                }
            }

            if !trainerBanner.isEmpty {
                Text(trainerBanner)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Theme.accentGold)
            }

            if let entry = entry {
                HStack(spacing: 8) {
                    if !entry.notes.isEmpty {
                        Button(action: { self.playGuide(entry, line: line.id) }) {
                            HStack(spacing: 4) {
                                Image(systemName: self.playingLine == line.id && self.chords.playingIndex != nil ? "stop.circle.fill" : "play.circle.fill")
                                Text("Hear melody")
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                        }
                        .help("Play this line's guide notes on your piano/synth")
                    }
                    LineTrainerPitchStrip(levels: hub.levels, targetNotes: entry.notes, active: hub.meterOn)
                }
                if !entry.cue.isEmpty {
                    Text(entry.cue)
                        .font(.system(size: 12.5))
                        .italic()
                        .foregroundColor(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                LineTrainerPitchStrip(levels: hub.levels, targetNotes: [], active: hub.meterOn)
            }

            HStack(spacing: 10) {
                Button(action: { self.toggleLineLoop() }) {
                    HStack(spacing: 6) {
                        Image(systemName: isTrainerRunning ? "stop.fill" : "play.fill")
                        Text(isTrainerRunning ? "Stop Trainer" : "Start Training Line \(idx + 1)")
                            .font(.system(size: 12, weight: .bold))
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!hasAudio)
                .help(hasAudio
                      ? "Counts you in (1-2-3-4) and stays on this line scoring your pitch until mastered (78%+), then moves to the next line."
                      : "Load or generate a song in 1 Create / 2 Stems to train with the guide singer.")

                StudioCheckbox(
                    title: "Hear guide first",
                    isOn: $callAndResponse
                )
                .disabled(!hasAudio)

                Button(progress.masteredLines.contains(idx) ? "Mastered ✓" : "Mark Mastered") {
                    self.markCurrentLineMastered()
                }
                .disabled(progress.masteredLines.contains(idx))
                .help("Manually mark this line mastered and move to the next line")

                Spacer(minLength: 4)

                StudioCheckbox(
                    title: "Live voice pitch",
                    isOn: Binding(get: { self.hub.meterOn }, set: { self.hub.setMeter(on: $0) })
                )
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.accent.opacity(0.45), lineWidth: 1))
    }

    private var phaseBadge: some View {
        Group {
            switch trainerPhase {
            case .idle:
                EmptyView()
            case .guideListen:
                badgePill("GUIDE SINGS — LISTEN", color: Theme.accentGold)
            case .countIn:
                badgePill("GET READY — COUNT-IN", color: Theme.warn)
            case .userSing:
                badgePill("YOUR TURN — SING!", color: Theme.good)
            case let .review(_, mastered, _):
                badgePill(mastered ? "LINE MASTERED" : "REPLAYING LINE", color: mastered ? Theme.good : Theme.warn)
            }
        }
    }

    private func badgePill(_ text: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 10, weight: .heavy))
                .tracking(0.8)
                .foregroundColor(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.16)))
    }

    private func toggleTrainer() {
        trainerEnabled.toggle()
        if trainerEnabled {
            trainerLineID = min(max(prompter.currentLine ?? 0, 0), max(0, prompter.sheet.lines.count - 1))
            trainerBanner = ""
        } else {
            stopLineLoop()
        }
    }

    private func selectTrainerLine(_ id: Int) {
        let clamped = min(max(id, 0), max(0, prompter.sheet.lines.count - 1))
        trainerLineID = clamped
        trainerBanner = ""
        if isTrainerRunning {
            startLineSequence(includeGuide: callAndResponse)
        } else if hub.duration > 0, let time = prompter.startTime(ofLine: clamped) {
            hub.seek(to: time)
            prompter.follow(position: time)
        } else {
            prompter.jump(toLine: clamped)
        }
    }

    private func toggleLineLoop() {
        if isTrainerRunning {
            stopLineLoop()
        } else {
            savedModeBeforeTrainer = hub.mode
            trainerBanner = ""
            // Turn on live mic pitch scoring automatically when authorized
            if !hub.meterOn && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                hub.setMeter(on: true)
            }
            startLineSequence(includeGuide: callAndResponse)
        }
    }

    private func startLineSequence(includeGuide: Bool) {
        trainerToken += 1
        guard hub.duration > 0,
              let range = prompter.timeRange(ofLine: trainerLineID, totalDuration: hub.duration) else {
            stopLineLoop()
            return
        }
        if includeGuide {
            trainerPhase = .guideListen
            hub.setMode(.full)
            hub.seek(to: max(0, range.start - 0.15))
            prompter.follow(position: range.start)
            if !hub.isPlaying { hub.play() }
        } else {
            beginCountIn()
        }
    }

    private func beginCountIn() {
        trainerToken += 1
        let token = trainerToken
        if hub.isPlaying { hub.pause() }
        scorer.reset()
        let beatSec = 60.0 / Double(max(hub.bpm, 40))

        for beat in 1...4 {
            let delay = Double(beat - 1) * beatSec
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard self.trainerToken == token, self.trainerEnabled else { return }
                self.trainerPhase = .countIn(beat: beat)
                // Crisp clave/woodblock count-in click (accented on beat 1)
                self.hub.hitDrum(pad: 14, velocity: beat == 1 ? 115 : 82)
            }
        }

        // Start singer's turn right on beat 5 (downbeat after 4-beat count-in)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0 * beatSec) {
            guard self.trainerToken == token, self.trainerEnabled else { return }
            self.beginUserSing()
        }
    }

    private func beginUserSing() {
        guard hub.duration > 0,
              let range = prompter.timeRange(ofLine: trainerLineID, totalDuration: hub.duration) else {
            stopLineLoop()
            return
        }
        scorer.reset()
        trainerPhase = .userSing
        hub.setMode(.karaoke)
        hub.seek(to: range.start)
        prompter.follow(position: range.start)
        if !hub.isPlaying { hub.play() }
    }

    private func finishUserSing() {
        trainerToken += 1
        let token = trainerToken
        if hub.isPlaying { hub.pause() }

        let hadVoice = scorer.hasEnoughVoice
        let score = scorer.score
        let mastered = scorer.isMastered
        progress.recordAttempt(line: trainerLineID, score: score, mastered: mastered)
        trainerPhase = .review(score: score, mastered: mastered, hadVoice: hadVoice)

        let totalLines = prompter.sheet.lines.count
        if mastered {
            if let next = progress.nextLine(after: trainerLineID, totalLines: totalLines) {
                trainerBanner = "Great job (\(score)%)! Advancing to Line \(next + 1)…"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    guard self.trainerToken == token, self.trainerEnabled else { return }
                    self.trainerLineID = next
                    self.trainerBanner = ""
                    self.startLineSequence(includeGuide: self.callAndResponse)
                }
            } else {
                trainerBanner = "All \(totalLines) lines mastered! You're ready for 5 Record."
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    guard self.trainerToken == token else { return }
                    self.stopLineLoop()
                }
            }
        } else {
            trainerBanner = hadVoice
                ? "Scored \(score)% (need \(scorer.masteryThreshold)% to master) — staying on Line \(trainerLineID + 1) and counting in again…"
                : "No voice heard — check Live voice pitch & mic level, counting in again…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                guard self.trainerToken == token, self.trainerEnabled else { return }
                self.trainerBanner = ""
                // Replay the same line (count-in -> sing again; never advance until mastered!)
                self.beginCountIn()
            }
        }
    }

    private func markCurrentLineMastered() {
        let totalLines = prompter.sheet.lines.count
        progress.recordAttempt(line: trainerLineID, score: max(progress.bestScores[trainerLineID] ?? 100, 100), mastered: true)
        if let next = progress.nextLine(after: trainerLineID, totalLines: totalLines) {
            selectTrainerLine(next)
        } else {
            trainerBanner = "All \(totalLines) lines mastered!"
            stopLineLoop()
        }
    }

    private func stopLineLoop() {
        trainerToken += 1
        guard trainerPhase != .idle else { return }
        trainerPhase = .idle
        if hub.isPlaying {
            hub.pause()
        }
        if let prev = savedModeBeforeTrainer {
            hub.setMode(prev)
            savedModeBeforeTrainer = nil
        }
    }

    private func handleTrainerTick(position: Double) {
        guard trainerEnabled, hub.isPlaying else { return }
        guard let range = prompter.timeRange(ofLine: trainerLineID, totalDuration: hub.duration) else { return }

        if trainerPhase == .guideListen && position >= range.end {
            // Guide finished this one line -> pause immediately and count the singer in!
            beginCountIn()
        } else if trainerPhase == .userSing && position >= range.end {
            // Singer finished this one line -> pause immediately, score pitch, and either advance or replay!
            finishUserSing()
        }
    }

    private func handleTrainerPitch(_ reading: TunerReading?) {
        guard trainerEnabled, trainerPhase == .userSing, let reading = reading else { return }
        let all = prompter.sheet.lines
        guard all.indices.contains(trainerLineID) else { return }
        let targetNotes = session.guide?.entry(for: all[trainerLineID].text)?.notes ?? []
        scorer.record(reading, targetNotes: targetNotes, activeKey: activeKaraokeKey)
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

/// Shows the line's guide melody note pills (lighting up any note you match live!) alongside
/// your live vocal pitch readout from the Yamaha MG10XU mic.
private struct LineTrainerPitchStrip: View {
    @ObservedObject var levels: MicLevels
    let targetNotes: [UInt8]
    let active: Bool

    var body: some View {
        let reading = active ? levels.tuner : nil
        return HStack(spacing: 6) {
            if !targetNotes.isEmpty {
                HStack(spacing: 4) {
                    ForEach(Array(targetNotes.prefix(12).enumerated()), id: \.offset) { _, midi in
                        let pc = Int(midi) % 12
                        let name = MusicalKey.rootNames[pc]
                        let hit = reading.map { ($0.midiNote % 12) == pc } ?? false
                        Text(name)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(hit ? Theme.inkOnAccent : Theme.accentGold)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(hit ? Theme.good : Theme.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .stroke(hit ? Color.clear : Theme.stroke, lineWidth: 1)
                            )
                    }
                }
            }

            Spacer(minLength: 4)

            if let r = reading {
                HStack(spacing: 5) {
                    Circle()
                        .fill(r.inTune ? Theme.good : Theme.accentGold)
                        .frame(width: 6, height: 6)
                    Text("You: \(r.noteName)")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundColor(r.inTune ? Theme.good : Theme.ink)
                    Text(r.inTune ? "in tune" : (r.cents < 0 ? "\(r.cents)¢" : "+\(r.cents)¢"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(r.inTune ? Theme.good : Theme.warn)
                }
            } else if active {
                Text("Sing to check pitch…")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.faint)
            }
        }
    }
}
