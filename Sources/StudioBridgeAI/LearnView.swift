import StudioBridgeCore
import SwiftUI

/// Learn: the AI suggests a drum part and a piano part for the song, and the app shows them in
/// time (lit pads, lit keys, a moving step) so they can be practised and then recorded.
struct LearnView: View {
    @ObservedObject var coach: CoachSession
    @ObservedObject var recording: RecordingSession
    @ObservedObject var hub: AudioHub
    @ObservedObject var bridge: BridgeController
    @ObservedObject var session: SongSession
    @State private var instrument = Instrument.drums
    @State private var pattern = 0

    enum Instrument: Hashable {
        case drums, piano
    }

    init(coach: CoachSession, recording: RecordingSession, hub: AudioHub, bridge: BridgeController, session: SongSession,
         initial: Instrument = .drums) {
        self.coach = coach
        self.recording = recording
        self.hub = hub
        self.bridge = bridge
        self.session = session
        _instrument = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 12) {
            Card { self.header }
            if instrument == .drums {
                self.drums
            } else {
                self.piano
            }
        }
        .onAppear { self.bridge.setDrumMode(self.instrument == .drums) }
        .onDisappear {
            self.coach.stop()
            self.bridge.setDrumMode(false)
        }
        .onChange(of: instrument) { now in
            self.coach.stop()
            self.bridge.setDrumMode(now == .drums)
        }
        .onChange(of: coach.lesson.drums?.kit) { kit in
            if let kit = kit { self.recording.setDrumKit(kit) }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Picker("", selection: $instrument) {
                Label("Drums on the pads", systemImage: "square.grid.2x2.fill").tag(Instrument.drums)
                Label("Piano", systemImage: "pianokeys").tag(Instrument.piano)
            }
            .pickerStyle(SegmentedPickerStyle())
            .labelsHidden()
            .frame(width: 300)
            Button(action: { self.instrument == .drums ? self.coach.suggestDrums() : self.coach.suggestPiano() }) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                    Text(self.hasLesson ? "Suggest a different part" : "Suggest a part for this song")
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(coach.isWorking || session.blueprint == nil || !session.hasKey)
            .help("Uses the AI model chosen on the Create tab")
            if coach.isWorking { ProgressView().controlSize(.small) }
            self.statusLine
            Spacer(minLength: 0)
        }
    }

    private var hasLesson: Bool {
        return instrument == .drums ? coach.lesson.drums != nil : coach.lesson.piano != nil
    }

    private var statusLine: some View {
        switch coach.status {
        case .idle:
            if session.blueprint == nil { return StatusText(kind: .idle, text: "Make or open a song on the Create tab first.") }
            if !session.hasKey { return StatusText(kind: .idle, text: "Sign in on the Create tab to get suggestions.") }
            return StatusText(kind: .idle, text: "")
        case let .working(text): return StatusText(kind: .working, text: text)
        case let .failed(text): return StatusText(kind: .failed, text: text)
        case let .done(text): return StatusText(kind: .done, text: text)
        }
    }

    private func empty(_ symbol: String, _ title: String, _ detail: String) -> some View {
        Card {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 34)).foregroundColor(Theme.faint)
                Text(title).font(.system(size: 17, weight: .semibold))
                Text(detail).foregroundColor(Theme.dim).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 520)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Listen, play along and speed: the same for both instruments.
    private func practiceControls(_ what: CoachSession.Playing, listenTitle: String) -> some View {
        let active = coach.playing == what
        return HStack(spacing: 8) {
            Button(action: {
                let stopping = active && self.coach.demonstrate
                self.coach.demonstrate = true
                if stopping { self.coach.stop() } else { self.restart(what) }
            }) {
                HStack(spacing: 6) {
                    Image(systemName: active && coach.demonstrate ? "stop.fill" : "play.fill")
                    Text(active && coach.demonstrate ? "Stop" : listenTitle).font(.system(size: 13, weight: .semibold))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .help("The app plays the part while the lights show what is being played")
            Button(action: {
                let stopping = active && !self.coach.demonstrate
                self.coach.demonstrate = false
                if stopping { self.coach.stop() } else { self.restart(what) }
            }) {
                HStack(spacing: 6) {
                    Image(systemName: active && !coach.demonstrate ? "stop.fill" : "hand.point.up.left.fill")
                    Text(active && !coach.demonstrate ? "Stop" : "My turn")
                }
            }
            .help("Only the lights run; you play the part")
            Picker("", selection: Binding(get: { self.coach.speed }, set: { self.coach.setSpeed($0) })) {
                Text("Half speed").tag(50)
                Text("Three-quarter speed").tag(75)
                Text("Full speed").tag(100)
            }
            .labelsHidden()
            .frame(width: 170)
            Text("\(hub.bpm * coach.speed / 100) BPM").font(.system(size: 12, design: .monospaced)).foregroundColor(Theme.dim)
        }
    }

    private func restart(_ what: CoachSession.Playing) {
        coach.stop()
        coach.toggle(what)
    }

    private func steps(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How to practise").font(.headline)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .heavy))
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Theme.surfaceRaised))
                    Text(line).font(.system(size: 12)).foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Drums

    private var drums: some View {
        Group {
            if let lesson = coach.lesson.drums {
                HStack(alignment: .top, spacing: 12) {
                    Card { self.drumPart(lesson) }
                    Card { self.padGuide(lesson) }
                        .frame(width: 340)
                }
                .frame(maxHeight: .infinity)
            } else {
                self.empty("square.grid.2x2.fill", "No drum part yet",
                           "Ask for a suggestion and the AI picks a kit for this song and writes a few one-bar patterns, from very easy to full. The pads already play the drum kit on this screen, so you can try them now.")
            }
        }
    }

    private func drumPart(_ lesson: DrumLesson) -> some View {
        let index = min(pattern, lesson.patterns.count - 1)
        let current = lesson.patterns[index]
        let active = coach.playing == .drums(index)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Kit").font(.headline)
                Picker("", selection: Binding(get: { self.recording.recording.drumKit }, set: { self.recording.setDrumKit($0) })) {
                    ForEach(DrumKit.kits, id: \.program) { kit in
                        Text(kit.name).tag(kit.program)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                .help("Suggested: \(DrumKit.kitName(lesson.kit)). Changing it changes the drums in the song too.")
                Text(lesson.why).font(.system(size: 12)).foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                ForEach(Array(lesson.patterns.enumerated()), id: \.offset) { position, item in
                    Button(action: {
                        self.coach.stop()
                        self.pattern = position
                    }) {
                        Text(item.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(
                                Group {
                                    if position == index {
                                        Capsule().fill(Theme.accentGradient)
                                    } else {
                                        Capsule().fill(Theme.surfaceRaised)
                                    }
                                }
                            )
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            if !current.tip.isEmpty {
                Text(current.tip).font(.system(size: 13)).italic().foregroundColor(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    Text("").frame(width: 104)
                    ForEach(0..<16, id: \.self) { step in
                        Text(step % 4 == 0 ? "\(step / 4 + 1)" : "·")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(step % 4 == 0 ? Theme.dim : Theme.faint)
                            .frame(maxWidth: .infinity)
                            .padding(.leading, step % 4 == 0 && step > 0 ? 5 : 0)
                    }
                }
                ForEach(current.lanes.reversed(), id: \.pad) { lane in
                    HStack(spacing: 3) {
                        Text("\(lane.pad + 1)  \(DrumKit.pads[lane.pad].name)")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 104, alignment: .leading)
                        ForEach(0..<16, id: \.self) { step in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(self.cellColor(hit: lane.steps.contains(step), now: active && self.coach.step == step))
                                .frame(height: 24)
                                .frame(maxWidth: .infinity)
                                .padding(.leading, step % 4 == 0 && step > 0 ? 5 : 0)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            self.practiceControls(.drums(index), listenTitle: "Listen")
            HStack(spacing: 8) {
                Button(action: { self.recording.addPattern(current.lanes.map { ($0.pad, $0.steps) }, named: current.name) }) {
                    HStack(spacing: 5) {
                        Image(systemName: "plus.circle.fill")
                        Text("Put this pattern in my song")
                    }
                }
                .disabled(recording.folder == nil || hub.isRecording)
                .help("Repeats this bar under the whole song as a take in the Drums part. Record your own playing over it on the Record tab when you are ready.")
                if case let .done(text) = recording.status { StatusText(kind: .done, text: text) }
                if case let .failed(text) = recording.status { StatusText(kind: .failed, text: text) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func cellColor(hit: Bool, now: Bool) -> Color {
        if hit { return now ? Color.white : Theme.accent }
        return now ? Color.white.opacity(0.22) : Color.white.opacity(0.07)
    }

    private static let padRows: [[Int]] = [[12, 13, 14, 15], [8, 9, 10, 11], [4, 5, 6, 7], [0, 1, 2, 3]]

    private func padGuide(_ lesson: DrumLesson) -> some View {
        let index = min(pattern, lesson.patterns.count - 1)
        let used = lesson.patterns[index].usedPads
        return VStack(alignment: .leading, spacing: 10) {
            Text("Your pads").font(.headline)
            VStack(spacing: 6) {
                ForEach(LearnView.padRows, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row, id: \.self) { pad in
                            self.padCell(pad, used: used.contains(pad))
                        }
                    }
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.55)))
            Text("Bright pads are the ones this pattern uses. They flash when it is their turn.")
                .font(.system(size: 11)).foregroundColor(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
            if !lesson.practice.isEmpty { self.steps(lesson.practice) }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func padCell(_ pad: Int, used: Bool) -> some View {
        let lit = coach.litPads.contains(pad)
        let pressed = bridge.pressedPads.contains(pad)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(lit ? Color.white : (used ? Theme.accent.opacity(0.85) : Color.white.opacity(0.10)))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(pressed ? Theme.accentWarm : Color.clear, lineWidth: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(pad + 1)").font(.system(size: 10, weight: .heavy))
                Text(DrumKit.pads[pad].name).font(.system(size: 10, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
            }
            .foregroundColor(lit ? .black : (used ? .white : Theme.faint))
            .padding(5)
        }
        .frame(height: 52)
        .contentShape(Rectangle())
        .onTapGesture { self.bridge.tapPad(pad) }
    }

    // MARK: Piano

    private var piano: some View {
        Group {
            if let lesson = coach.lesson.piano {
                HStack(alignment: .top, spacing: 12) {
                    Card { self.pianoPart(lesson) }
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            if !lesson.practice.isEmpty { self.steps(lesson.practice) }
                            Text("When it feels good, add a Piano part on the Record tab and record your playing over the song.")
                                .font(.system(size: 12)).foregroundColor(Theme.faint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                    }
                    .frame(width: 300)
                }
                .frame(maxHeight: .infinity)
            } else {
                self.empty("pianokeys", "No piano part yet",
                           "Ask for a suggestion and the AI writes what each hand plays on every chord of this song, with a rhythm that fits. The piano can then play it to you while the keys light up here.")
            }
        }
    }

    private func pianoPart(_ lesson: PianoLesson) -> some View {
        let active = coach.playing == .piano
        let index = active ? coach.bar % lesson.bars.count : 0
        let current = lesson.bars[index]
        return VStack(alignment: .leading, spacing: 10) {
            if !lesson.style.isEmpty {
                Text(lesson.style).font(.system(size: 13)).italic().foregroundColor(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(lesson.bars.enumerated()), id: \.offset) { position, bar in
                        Text(bar.chord)
                            .font(.system(size: 15, weight: .heavy, design: .rounded))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                Group {
                                    if position == index && active {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.accentGradient)
                                    } else {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceRaised)
                                    }
                                }
                            )
                    }
                }
            }
            HStack(spacing: 18) {
                self.hand("Left hand", current.left)
                self.hand("Right hand", current.right)
            }
            HStack(spacing: 3) {
                Text("Right hand plays").font(.system(size: 12)).foregroundColor(Theme.dim).frame(width: 110, alignment: .leading)
                ForEach(0..<current.stepCount, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(self.cellColor(hit: current.steps.contains(step), now: active && self.coach.step == step))
                        .frame(height: 22)
                        .frame(maxWidth: .infinity)
                        .padding(.leading, step % 4 == 0 && step > 0 ? 5 : 0)
                }
            }
            PianoStripView(held: (active ? coach.litKeys : Set(current.left + current.right)).union(bridge.heldKeys),
                           key: bridge.config.key, splitNote: nil)
                .frame(height: 70)
            Spacer(minLength: 0)
            self.practiceControls(.piano, listenTitle: "Listen on the piano")
            if bridge.midi.pianoName == nil {
                Text("Connect the piano to hear the part; the keys above light up either way.")
                    .font(.system(size: 12)).foregroundColor(Theme.faint)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func hand(_ title: String, _ notes: [UInt8]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundColor(Theme.dim)
            Text(notes.map { MIDINote.name($0) }.joined(separator: "  "))
                .font(.system(size: 17, weight: .heavy, design: .monospaced))
        }
    }
}
