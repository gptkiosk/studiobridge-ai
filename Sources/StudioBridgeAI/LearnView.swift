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
            StudioSegmented(
                selection: $instrument,
                items: [
                    StudioSegmented.Item(.drums, "Drums on pads", icon: "square.grid.2x2.fill"),
                    StudioSegmented.Item(.piano, "Piano", icon: "pianokeys"),
                ]
            )
            .frame(width: 310)

            Button(action: { self.instrument == .drums ? self.coach.suggestDrums() : self.coach.suggestPiano() }) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                    Text(self.hasLesson ? "Suggest a different part" : "Suggest a part for this song")
                        .font(.system(size: 12.5, weight: .bold))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(coach.isWorking || session.blueprint == nil || !session.hasKey)
            .help("Uses the AI model chosen in Studio Settings")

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
            if !session.hasKey { return StatusText(kind: .idle, text: "Sign in via Studio Settings to get suggestions.") }
            return StatusText(kind: .idle, text: "")
        case let .working(text): return StatusText(kind: .working, text: text)
        case let .failed(text): return StatusText(kind: .failed, text: text)
        case let .done(text): return StatusText(kind: .done, text: text)
        }
    }

    private func empty(_ symbol: String, _ title: String, _ detail: String) -> some View {
        Card {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 36)).foregroundColor(Theme.accent.opacity(0.45))
                Text(title).font(.system(size: 17, weight: .bold)).foregroundColor(Theme.ink)
                Text(detail).font(.system(size: 13)).foregroundColor(Theme.dim).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 500)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private static let speedOptions: [StudioDropdown<Int>.Option] = [
        StudioDropdown.Option(value: 50, label: "Half speed"),
        StudioDropdown.Option(value: 75, label: "Three-quarter speed"),
        StudioDropdown.Option(value: 100, label: "Full speed"),
    ]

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
                    Text(active && coach.demonstrate ? "Stop" : listenTitle).font(.system(size: 13, weight: .bold))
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

            StudioDropdown(
                selection: Binding(get: { self.coach.speed }, set: { self.coach.setSpeed($0) }),
                options: LearnView.speedOptions
            )
            .frame(width: 162)

            Text("\(hub.bpm * coach.speed / 100) BPM")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(Theme.accentGold)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.surfaceWell))
        }
    }

    private func restart(_ what: CoachSession.Playing) {
        coach.stop()
        coach.toggle(what)
    }

    private func steps(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("HOW TO PRACTISE")
                .font(.system(size: 10.5, weight: .bold))
                .tracking(1.1)
                .foregroundColor(Theme.accentGold)
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(alignment: .top, spacing: 9) {
                    Text("\(index + 1)")
                        .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                        .foregroundColor(Theme.accentGold)
                        .frame(width: 19, height: 19)
                        .background(Circle().fill(Theme.surfaceWell))
                        .overlay(Circle().stroke(Theme.accent.opacity(0.45), lineWidth: 1))
                    Text(line)
                        .font(.system(size: 12))
                        .foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: Drums

    private var kitOptions: [StudioDropdown<Int>.Option] {
        return DrumKit.kits.map { StudioDropdown.Option(value: $0.program, label: $0.name) }
    }

    private var drums: some View {
        Group {
            if let lesson = coach.lesson.drums {
                HStack(alignment: .top, spacing: 12) {
                    Card { self.drumPart(lesson) }
                    Card { self.padGuide(lesson) }
                        .frame(width: 344)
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
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                ForEach(Array(lesson.patterns.enumerated()), id: \.offset) { position, item in
                    let selected = (position == index)
                    Button(action: {
                        self.coach.stop()
                        self.pattern = position
                    }) {
                        Text(item.name)
                            .font(.system(size: 12, weight: selected ? .bold : .semibold))
                            .foregroundColor(selected ? Theme.inkOnAccent : Theme.dim)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5.5)
                            .background(
                                Group {
                                    if selected {
                                        Capsule().fill(Theme.warmBarGradient)
                                    } else {
                                        Capsule().fill(Theme.surfaceWell)
                                    }
                                }
                            )
                            .overlay(Capsule().stroke(selected ? Color.clear : Theme.stroke, lineWidth: 1))
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                Spacer(minLength: 0)
            }

            if !current.tip.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.warn)
                    Text(current.tip)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.warn.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.warn.opacity(0.28), lineWidth: 1))
            }

            // Recessed step-sequencer tray
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("STEP GRID")
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(1.0)
                        .foregroundColor(Theme.faint)
                        .frame(width: 98, alignment: .leading)
                    ForEach(0..<16, id: \.self) { step in
                        Text(step % 4 == 0 ? "\(step / 4 + 1)" : "·")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundColor(step % 4 == 0 ? Theme.accentGold : Theme.faint)
                            .frame(maxWidth: .infinity)
                            .padding(.leading, step % 4 == 0 && step > 0 ? 6 : 0)
                    }
                }
                ForEach(current.lanes.reversed(), id: \.pad) { lane in
                    HStack(spacing: 4) {
                        HStack(spacing: 5) {
                            Text("\(lane.pad + 1)")
                                .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                                .foregroundColor(Theme.accentGold)
                                .frame(width: 18, alignment: .trailing)
                            Text(DrumKit.pads[lane.pad].name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Theme.ink)
                                .lineLimit(1)
                        }
                        .frame(width: 98, alignment: .leading)
                        ForEach(0..<16, id: \.self) { step in
                            let hit = lane.steps.contains(step)
                            let now = active && self.coach.step == step
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(self.cellColor(hit: hit, now: now))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .stroke(now ? Theme.accentGold : (hit ? Theme.accentGold.opacity(0.45) : Theme.stroke), lineWidth: now ? 1.5 : 0.75)
                                )
                                .frame(height: 32)
                                .frame(maxWidth: .infinity)
                                .padding(.leading, step % 4 == 0 && step > 0 ? 6 : 0)
                        }
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))

            // Practice guide sits neatly right below the sequencer so neither column has dead space
            if !lesson.practice.isEmpty {
                self.steps(lesson.practice)
                    .padding(.top, 2)
            }

            Spacer(minLength: 4)
            StudioDivider()

            VStack(alignment: .leading, spacing: 8) {
                self.practiceControls(.drums(index), listenTitle: "Listen")
                HStack(spacing: 10) {
                    Button(action: { self.recording.addPattern(current.lanes.map { ($0.pad, $0.steps) }, named: current.name) }) {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .foregroundColor(Theme.accentGold)
                            Text("Put this pattern in my song")
                        }
                    }
                    .disabled(recording.folder == nil || hub.isRecording)
                    .help("Repeats this bar under the whole song as a take in the Drums part. Record your own playing over it on the Record tab when you are ready.")
                    if case let .done(text) = recording.status { StatusText(kind: .done, text: text) }
                    if case let .failed(text) = recording.status { StatusText(kind: .failed, text: text) }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func cellColor(hit: Bool, now: Bool) -> Color {
        if hit { return now ? Theme.ink : Theme.accent }
        return now ? Theme.accentGold.opacity(0.22) : Theme.surfaceRaised.opacity(0.65)
    }

    private static let padRows: [[Int]] = [[12, 13, 14, 15], [8, 9, 10, 11], [4, 5, 6, 7], [0, 1, 2, 3]]

    private func padGuide(_ lesson: DrumLesson) -> some View {
        let index = min(pattern, lesson.patterns.count - 1)
        let used = lesson.patterns[index].usedPads
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Your Maschine pads")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(Theme.ink)
                Spacer()
                Text("tap to test")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.faint)
            }

            VStack(spacing: 6) {
                ForEach(LearnView.padRows, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row, id: \.self) { pad in
                            self.padCell(pad, used: used.contains(pad))
                        }
                    }
                }
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceWell))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.stroke, lineWidth: 1))

            Text("Lit pads are used in this pattern and flash in time.")
                .font(.system(size: 11.5)).foregroundColor(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)

            StudioDivider()

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text("DRUM KIT")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(1.1)
                        .foregroundColor(Theme.accentGold)
                    Spacer()
                    StudioDropdown(
                        selection: Binding(get: { self.recording.recording.drumKit }, set: { self.recording.setDrumKit($0) }),
                        options: kitOptions
                    )
                    .frame(width: 136)
                    .help("Suggested: \(DrumKit.kitName(lesson.kit)). Changing it changes the drums in the song too.")
                }
                Text(lesson.why)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func padCell(_ pad: Int, used: Bool) -> some View {
        let lit = coach.litPads.contains(pad)
        let pressed = bridge.pressedPads.contains(pad)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    lit
                    ? Color(red: 0.99, green: 0.95, blue: 0.86)
                    : (used ? Color(red: 0.92, green: 0.86, blue: 0.77) : Theme.surfaceRaised.opacity(0.75))
                )
            if lit || used {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                        RadialGradient(
                            gradient: Gradient(colors: [
                                (lit ? Theme.accentGold : Theme.accent).opacity(lit ? 0.95 : 0.72),
                                (lit ? Theme.accent : Theme.accentWarm).opacity(lit ? 0.45 : 0.12),
                            ]),
                            center: .center,
                            startRadius: 2,
                            endRadius: lit ? 52 : 38
                        )
                    )
            }
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(pressed ? Theme.accentGold : (lit ? Color.white : Theme.stroke), lineWidth: pressed || lit ? 2 : 0.75)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(pad + 1)").font(.system(size: 9.5, weight: .heavy))
                Text(DrumKit.pads[pad].name).font(.system(size: 9.5, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
            }
            .foregroundColor((lit || used) ? Theme.inkOnAccent : Theme.faint)
            .padding(5)
        }
        .frame(height: 58)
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
                        VStack(alignment: .leading, spacing: 12) {
                            if !lesson.practice.isEmpty { self.steps(lesson.practice) }
                            StudioDivider()
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "record.circle")
                                    .foregroundColor(Theme.accentGold)
                                    .font(.system(size: 13))
                                Text("When it feels good, add a Piano part on the Record tab and record your playing over the song.")
                                    .font(.system(size: 12))
                                    .foregroundColor(Theme.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxHeight: .infinity, alignment: .topLeading)
                    }
                    .frame(width: 304)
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
        return VStack(alignment: .leading, spacing: 13) {
            if !lesson.style.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.warn)
                    Text(lesson.style)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.warn.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.warn.opacity(0.28), lineWidth: 1))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(lesson.bars.enumerated()), id: \.offset) { position, bar in
                        let selected = (position == index)
                        Text(bar.chord)
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .foregroundColor(selected && active ? Theme.inkOnAccent : Theme.ink)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(
                                Group {
                                    if selected && active {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.warmBarGradient)
                                    } else {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceWell)
                                    }
                                }
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(selected ? Theme.accentGold : Theme.strokeStrong, lineWidth: selected ? 1.5 : 1)
                            )
                    }
                }
            }

            HStack(spacing: 12) {
                self.handCard("LEFT HAND", current.left, tint: Theme.accentGold)
                self.handCard("RIGHT HAND", current.right, tint: Theme.yamahaBlue)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    Text("Right hand")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.dim)
                        .frame(width: 78, alignment: .leading)
                    ForEach(0..<current.stepCount, id: \.self) { step in
                        let hit = current.steps.contains(step)
                        let now = active && self.coach.step == step
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(self.cellColor(hit: hit, now: now))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .stroke(now ? Theme.accentGold : Theme.stroke, lineWidth: now ? 1.5 : 0.75)
                            )
                            .frame(height: 26)
                            .frame(maxWidth: .infinity)
                            .padding(.leading, step % 4 == 0 && step > 0 ? 6 : 0)
                    }
                }

                PianoStripView(
                    held: (active ? coach.litKeys : Set(current.left + current.right)).union(bridge.heldKeys),
                    key: bridge.config.key,
                    splitNote: nil
                )
                .frame(height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.black.opacity(0.6), lineWidth: 1)
                )
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))

            Spacer(minLength: 4)
            StudioDivider()

            VStack(alignment: .leading, spacing: 6) {
                self.practiceControls(.piano, listenTitle: "Listen on the piano")
                if bridge.midi.pianoName == nil {
                    Text("Connect the Yamaha P-125 to hear the part; the keys above light up either way.")
                        .font(.system(size: 11.5)).foregroundColor(Theme.faint)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func handCard(_ title: String, _ notes: [UInt8], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(1.1)
                .foregroundColor(tint)
            Text(notes.map { MIDINote.name($0) }.joined(separator: "   "))
                .font(.system(size: 17, weight: .heavy, design: .monospaced))
                .foregroundColor(Theme.ink)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceWell))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }
}
