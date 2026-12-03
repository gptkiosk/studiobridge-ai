import AppKit
import StudioBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// Record: add your own voice and instruments on top of the song, pick the best takes, and
/// save the finished song as one file.
struct RecordView: View {
    @ObservedObject var recording: RecordingSession
    @ObservedObject var hub: AudioHub
    @ObservedObject var bridge: BridgeController
    @ObservedObject var session: SongSession
    @ObservedObject var prompter: Teleprompter

    var body: some View {
        VStack(spacing: 12) {
            RecordTransport(recording: recording, hub: hub, clock: hub.clock)
            if recording.folder == nil {
                Card {
                    VStack(spacing: 8) {
                        Image(systemName: "record.circle").font(.system(size: 34)).foregroundColor(Theme.faint)
                        Text("No song yet").font(.system(size: 17, weight: .semibold))
                        Text("Make or open a song on the Create tab. Your recordings are kept in that song's folder.")
                            .foregroundColor(Theme.dim)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        Card { self.nowSinging }
                        Card { self.source }
                    }
                    Card { self.parts }
                        .frame(width: 450)
                }
                .frame(maxHeight: .infinity)
                Card { self.finish }
            }
        }
        .onAppear { self.syncPads() }
        .onDisappear { self.bridge.setDrumMode(false) }
        .onChange(of: recording.armed) { _ in self.syncPads() }
    }

    /// The pads play drums only while a drum part is the one being recorded.
    private func syncPads() {
        bridge.setDrumMode(recording.armedPart?.isDrums == true)
    }

    // MARK: Words

    private var nowSinging: some View {
        let lines = prompter.sheet.lines
        let current = prompter.currentLine.flatMap { lines.indices.contains($0) ? $0 : nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if hub.isRecording {
                    Circle().fill(Color.red).frame(width: 10, height: 10)
                    Text(hub.clock.countingIn ? "COUNT-IN" : "RECORDING").font(.system(size: 11, weight: .heavy)).tracking(1.5).foregroundColor(.red)
                } else {
                    Text("WORDS").font(.system(size: 11, weight: .heavy)).tracking(1.5).foregroundColor(Theme.accent)
                }
            }
            if lines.isEmpty {
                Text("No lyrics in this song.").foregroundColor(Theme.dim)
            } else {
                Text(current.map { lines[$0].text } ?? lines[0].text)
                    .font(.system(size: 27, weight: .heavy, design: .rounded))
                    .foregroundColor(current == nil ? Theme.dim : .white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(self.nextLine(after: current, in: lines))
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
    }

    private func nextLine(after current: Int?, in lines: [LyricSheet.Line]) -> String {
        let next = current.map { $0 + 1 } ?? 1
        return lines.indices.contains(next) ? lines[next].text : ""
    }

    // MARK: What is being recorded

    private var source: some View {
        let part = recording.armedPart
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Record into").font(.headline)
                Picker("", selection: Binding(get: { self.recording.armed }, set: { self.recording.arm($0) })) {
                    ForEach(recording.recording.parts) { part in
                        Text(part.name).tag(part.id)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
                .disabled(hub.isRecording)
                Spacer(minLength: 0)
                Menu {
                    ForEach(["Guitar", "Piano", "Bass", "Strings", "Other instrument"], id: \.self) { name in
                        Button(name) { self.recording.addPart(named: name) }
                    }
                    Divider()
                    Button("Drums on the pads") { self.recording.addPart(named: "Drums", drums: true) }
                        .disabled(!DrumKit.isAvailable)
                } label: {
                    Label("Add a part", systemImage: "plus")
                }
                .frame(width: 130)
                .disabled(hub.isRecording)
            }
            if part?.isDrums == true {
                HStack(spacing: 10) {
                    Image(systemName: "square.grid.4x3.fill").foregroundColor(Theme.accent)
                    Text("The Maschine pads play the built-in drum kit. Try them now; press Record to keep a pass.")
                        .font(.system(size: 12)).foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Text("Tidy the timing").font(.system(size: 12))
                    Picker("", selection: Binding(get: { self.recording.recording.drumSnap }, set: { self.recording.setDrumSnap($0) })) {
                        Text("As played").tag(0)
                        Text("To eighth notes").tag(2)
                        Text("To sixteenth notes").tag(4)
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    .help("Pulls each hit onto the nearest beat step at \(hub.bpm) BPM")
                }
                Text(DrumKit.pads.prefix(8).enumerated().map { "\($0.offset + 1) \($0.element.name)" }.joined(separator: "  ·  "))
                    .font(.system(size: 11)).foregroundColor(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                MeterBar(label: "L  Mic 1", level: hub.levels.left, clipping: hub.levels.clipLeft, active: hub.meterOn)
                MeterBar(label: "R  Mic 2", level: hub.levels.right, clipping: hub.levels.clipRight, active: hub.meterOn)
                HStack(spacing: 8) {
                    Toggle("Show levels", isOn: Binding(get: { self.hub.meterOn }, set: { self.hub.setMeter(on: $0) }))
                        .toggleStyle(CheckboxToggleStyle())
                    Text("from \(hub.resolvedInputName)").font(.system(size: 12)).foregroundColor(Theme.dim)
                }
                Text("Whatever reaches the mixer is recorded: a mic, a guitar, the piano. Wear headphones so the speaker is not recorded too.")
                    .font(.system(size: 12)).foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Parts and takes

    private var parts: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your parts").font(.headline)
                Spacer()
                Text("Ticked takes are in the song; a newer take replaces an older one where they overlap.")
                    .font(.system(size: 11)).foregroundColor(Theme.faint)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(recording.recording.parts) { part in
                        self.block(part)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func block(_ part: Part) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: part.isVocal ? "music.mic" : (part.isDrums ? "square.grid.2x2.fill" : "guitars.fill"))
                    .foregroundColor(recording.armed == part.id ? Theme.accentWarm : Theme.dim)
                    .frame(width: 20)
                Text(part.name).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Slider(value: Binding(get: { Double(part.level) }, set: { self.recording.setLevel(Float($0), part: part.id) }), in: 0...1)
                    .frame(width: 110)
                    .help("How loud this part is in the song")
                Button(action: { self.recording.setMuted(!part.muted, part: part.id) }) {
                    Image(systemName: part.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundColor(part.muted ? Theme.accentWarm : .white)
                        .frame(width: 22)
                }
                .buttonStyle(PlainButtonStyle())
                .help(part.muted ? "Switched off: not heard and not exported" : "Switch this part off")
                Menu {
                    if !part.isDrums {
                        Button("Bring in an audio file…") { self.chooseFile(for: part.id) }
                        if part.imported != nil {
                            Button("Stop using the file") { self.recording.removeImport(part: part.id) }
                        }
                    }
                    if !part.isVocal {
                        Button("Remove this part") { self.recording.removePart(part.id) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(BorderlessButtonMenuStyle())
                .frame(width: 30)
            }
            if let imported = part.imported {
                Text("Using the file \(imported)").font(.system(size: 12)).foregroundColor(Theme.dim)
            } else if part.takes.isEmpty {
                Text(recording.armed == part.id ? "No takes yet. Press the red button to record." : "No takes yet.")
                    .font(.system(size: 12)).foregroundColor(Theme.faint)
            } else {
                ForEach(Array(part.takes.enumerated()), id: \.element.id) { index, take in
                    HStack(spacing: 8) {
                        Toggle("", isOn: Binding(get: { take.included }, set: { self.recording.setIncluded($0, take: take.id) }))
                            .toggleStyle(CheckboxToggleStyle())
                            .labelsHidden()
                        Text("Take \(index + 1)").font(.system(size: 12, weight: .semibold))
                        Text("\(DeckMath.timeText(take.start)) – \(DeckMath.timeText(take.end))")
                            .font(.system(size: 12, design: .monospaced)).foregroundColor(Theme.dim)
                        Spacer(minLength: 0)
                        Button(action: { self.recording.audition(take: take.id) }) {
                            Image(systemName: "play.circle.fill").font(.system(size: 16))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .foregroundColor(Theme.accent)
                        .help("Play the song from just before this take")
                        Button(action: { self.recording.removeTake(take.id) }) {
                            Image(systemName: "trash").font(.system(size: 12))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .foregroundColor(Theme.dim)
                        .help("Move this take to the Trash")
                    }
                    .padding(.leading, 28)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(recording.armed == part.id ? Theme.surfaceRaised : Theme.surface))
        .contentShape(Rectangle())
        .onTapGesture { self.recording.arm(part.id) }
    }

    private func chooseFile(for part: Int) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose an audio file that starts where the song starts."
        if panel.runModal() == .OK, let url = panel.url {
            recording.importAudio(url, into: part)
        }
    }

    // MARK: Finishing

    private var finish: some View {
        let polish = recording.recording.polish
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Vocal polish").font(.system(size: 11)).foregroundColor(Theme.dim)
                    Picker("", selection: Binding(get: { polish.preset }, set: { self.recording.setPolish(VocalPolish(preset: $0, reverb: polish.reverb)) })) {
                        ForEach(PolishPreset.allCases, id: \.self) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .labelsHidden()
                    .frame(width: 240)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Room sound").font(.system(size: 11)).foregroundColor(Theme.dim)
                    Slider(value: Binding(get: { Double(polish.reverb) }, set: { self.recording.setPolish(VocalPolish(preset: polish.preset, reverb: Float($0))) }), in: 0...1)
                        .frame(width: 110)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Timing").font(.system(size: 11)).foregroundColor(Theme.dim)
                    Stepper(value: Binding(get: { self.recording.recording.nudgeMs }, set: { self.recording.setNudge($0) }), in: -500...500, step: 5) {
                        Text((recording.recording.nudgeMs > 0 ? "+" : "") + "\(recording.recording.nudgeMs) ms")
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 60, alignment: .trailing)
                    }
                    .help("If your recordings sound late against the music, go negative; if early, go positive")
                }
                Spacer(minLength: 0)
                Picker("", selection: Binding(get: { self.recording.recording.format }, set: { self.recording.setFormat($0) })) {
                    ForEach(ExportFormat.allCases, id: \.self) { format in
                        Text(format.title).tag(format)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
                Button(action: { self.recording.export(title: self.session.blueprint?.title ?? self.recording.folder?.lastPathComponent ?? "Song") }) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down.fill")
                        Text("Save finished song").font(.system(size: 13, weight: .semibold))
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(recording.isExporting || hub.isRecording)
                .help("Mixes everything you can hear now into one file. The metronome is left out.")
            }
            HStack(spacing: 10) {
                if recording.isExporting {
                    ProgressView(value: recording.progress).frame(width: 160)
                }
                self.statusLine
                if let message = hub.message {
                    StatusText(kind: .failed, text: message)
                }
                Spacer(minLength: 0)
                if let url = recording.lastExport {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
        }
    }

    private var statusLine: some View {
        switch recording.status {
        case .idle: return StatusText(kind: .idle, text: "What you hear is what is saved: levels, switched-off tracks, guide singer and key all carry over.")
        case let .working(text): return StatusText(kind: .working, text: text)
        case let .failed(text): return StatusText(kind: .failed, text: text)
        case let .done(text): return StatusText(kind: .done, text: text)
        }
    }
}

/// Music controls with a record button.
private struct RecordTransport: View {
    @ObservedObject var recording: RecordingSession
    @ObservedObject var hub: AudioHub
    @ObservedObject var clock: PlaybackClock
    @State private var scrub: Double?

    var body: some View {
        Card {
            HStack(spacing: 12) {
                Button(action: { self.recording.toggleRecording() }) {
                    Image(systemName: hub.isRecording ? "stop.fill" : "circle.fill")
                        .font(.system(size: hub.isRecording ? 18 : 22))
                        .foregroundColor(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Color(red: 0.92, green: 0.20, blue: 0.24)))
                        .overlay(Circle().stroke(Color.white.opacity(hub.isRecording ? 0.9 : 0.25), lineWidth: 2))
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(!recording.canRecord)
                .opacity(recording.canRecord ? 1 : 0.4)
                .help(hub.isRecording ? "Stop and keep this take" : "Record from here, with a bar of run-up")
                Button(action: { self.hub.restart(playing: false) }) {
                    Image(systemName: "backward.end.fill").font(.system(size: 14))
                }
                .buttonStyle(RoundButtonStyle())
                .help("Back to the start")
                Button(action: { self.hub.skip(by: -10) }) {
                    Image(systemName: "gobackward.10").font(.system(size: 16))
                }
                .buttonStyle(RoundButtonStyle())
                .help("Back 10 seconds")
                Button(action: { self.hub.togglePlay() }) {
                    Image(systemName: hub.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17))
                }
                .buttonStyle(RoundButtonStyle(size: 44))
                .disabled(!hub.canPlay && hub.extras.isEmpty)
                .help(hub.isPlaying ? "Pause" : "Listen")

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
                .disabled(hub.duration == 0 || hub.isRecording)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Guide singer").font(.system(size: 11)).foregroundColor(Theme.dim)
                    Picker("", selection: Binding(get: { self.hub.mode }, set: { self.hub.setMode($0) })) {
                        Text("Full").tag(KaraokeMode.full)
                        Text("Quiet").tag(KaraokeMode.practice)
                        Text("Off").tag(KaraokeMode.karaoke)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .labelsHidden()
                    .frame(width: 170)
                    .help("How loud the AI singer is, while recording and in the saved song")
                }
            }
        }
    }
}
