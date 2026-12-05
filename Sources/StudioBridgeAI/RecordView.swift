import AppKit
import AVFoundation
import StudioBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// Record: add your own voice, acoustic guitar, piano, and pad drums over the song,
/// pick the best takes, and save the finished song as one file.
struct RecordView: View {
    @ObservedObject var recording: RecordingSession
    @ObservedObject var hub: AudioHub
    @ObservedObject var bridge: BridgeController
    @ObservedObject var session: SongSession
    @ObservedObject var prompter: Teleprompter

    private static let snapOptions: [StudioDropdown<Int>.Option] = [
        StudioDropdown.Option(value: 0, label: "As played"),
        StudioDropdown.Option(value: 2, label: "To eighth notes"),
        StudioDropdown.Option(value: 4, label: "To sixteenth notes"),
    ]

    private var formatOptions: [StudioDropdown<ExportFormat>.Option] {
        return ExportFormat.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
    }

    private var polishItems: [StudioSegmented<PolishPreset>.Item] {
        return PolishPreset.allCases.map { StudioSegmented.Item($0, $0.title) }
    }

    private var tuneOptions: [StudioDropdown<VocalTuneStyle>.Option] {
        return VocalTuneStyle.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
    }

    private var guitarToneOptions: [StudioDropdown<GuitarTonePreset>.Option] {
        return GuitarTonePreset.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
    }

    var body: some View {
        VStack(spacing: 12) {
            RecordTransport(recording: recording, hub: hub, clock: hub.clock)
            if recording.folder == nil {
                Card {
                    VStack(spacing: 10) {
                        Image(systemName: "record.circle").font(.system(size: 36)).foregroundColor(Theme.accent.opacity(0.45))
                        Text("No song yet").font(.system(size: 17, weight: .bold)).foregroundColor(Theme.ink)
                        Text("Make or open a song on the Create tab. Your recordings are kept in that song's folder.")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.dim)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        Card { self.nowSinging }
                        Card { self.inputMonitor }
                    }
                    Card { self.parts }
                        .frame(width: 458)
                }
                .frame(maxHeight: .infinity)
                Card { self.finish }
            }
        }
        .onAppear {
            self.syncPads()
            self.autoEnableMeterIfAuthorized()
        }
        .onDisappear { self.bridge.setDrumMode(false) }
        .onChange(of: recording.armed) { _ in
            self.syncPads()
            self.autoEnableMeterIfAuthorized()
        }
    }

    /// The pads play drums only while a drum part is the one being recorded.
    private func syncPads() {
        bridge.setDrumMode(recording.armedPart?.isDrums == true)
    }

    /// Turns live Yamaha mixer meters on automatically when recording audio,
    /// as long as macOS microphone permission is already granted (safe for headless CI).
    private func autoEnableMeterIfAuthorized() {
        guard recording.armedPart?.isDrums != true, !hub.meterOn else { return }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
            hub.setMeter(on: true)
        }
    }

    // MARK: Words

    private var nowSinging: some View {
        let lines = prompter.sheet.lines
        let current = prompter.currentLine.flatMap { lines.indices.contains($0) ? $0 : nil }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                if hub.isRecording {
                    Circle()
                        .fill(Theme.recordRed)
                        .frame(width: 9, height: 9)
                        .shadow(color: Theme.recordRed.opacity(0.8), radius: 5)
                    Text(hub.clock.countingIn ? "COUNT-IN" : "RECORDING")
                        .font(.system(size: 10.5, weight: .heavy))
                        .tracking(1.5)
                        .foregroundColor(Theme.recordRed)
                } else {
                    Text("LYRICS PROMPTER")
                        .font(.system(size: 10.5, weight: .heavy))
                        .tracking(1.4)
                        .foregroundColor(Theme.accentGold)
                }
                Spacer()
            }
            if lines.isEmpty {
                Text("No lyrics in this song.")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.dim)
            } else {
                Text(current.map { lines[$0].text } ?? lines[0].text)
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .foregroundColor(current == nil ? Theme.dim : Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(self.nextLine(after: current, in: lines))
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
    }

    private func nextLine(after current: Int?, in lines: [LyricSheet.Line]) -> String {
        let next = current.map { $0 + 1 } ?? 1
        return lines.indices.contains(next) ? lines[next].text : ""
    }

    // MARK: Active input monitor (follows whichever part is armed on the right)

    private var inputMonitor: some View {
        let part = recording.armedPart
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("RECORDING INTO")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.1)
                    .foregroundColor(Theme.faint)
                Text(part?.name ?? "My vocal")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(Theme.accentGold)
                Spacer()
                if part?.isDrums != true {
                    Text(hub.resolvedInputName)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.dim)
                }
            }

            if part?.isDrums == true {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.grid.4x3.fill").foregroundColor(Theme.accentGold)
                        Text("Your Maschine pads play the built-in drum kit. Tap to test, then press Record.")
                            .font(.system(size: 12)).foregroundColor(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Text("Tidy the timing")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Theme.dim)
                        StudioDropdown(
                            selection: Binding(get: { self.recording.recording.drumSnap }, set: { self.recording.setDrumSnap($0) }),
                            options: RecordView.snapOptions
                        )
                        .frame(width: 168)
                        .help("Pulls each hit onto the nearest beat step at \(hub.bpm) BPM")
                    }
                    Text(DrumKit.pads.prefix(8).enumerated().map { "\($0.offset + 1) \($0.element.name)" }.joined(separator: "  ·  "))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceWell))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    MeterBar(label: "L  Mixer", level: hub.levels.left, clipping: hub.levels.clipLeft, active: hub.meterOn)
                    MeterBar(label: "R  Mixer", level: hub.levels.right, clipping: hub.levels.clipRight, active: hub.meterOn)
                    StudioDivider()
                    GuitarTunerStrip(levels: hub.levels, active: hub.meterOn)
                    StudioDivider()
                    HStack(spacing: 8) {
                        StudioCheckbox(
                            title: "Live mixer levels",
                            isOn: Binding(get: { self.hub.meterOn }, set: { self.hub.setMeter(on: $0) })
                        )
                        Spacer(minLength: 4)
                        gainHintBadge
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceWell))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.stroke, lineWidth: 1))

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "headphones")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.accentGold)
                        .padding(.top, 1)
                    Text("Records whatever reaches your Yamaha MG10XU — vocals (Ch 1–2) and acoustic guitar transducer (Ch 3). Wear headphones so the backing track stays out of the mix.")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private var gainHintBadge: some View {
        let peak = max(hub.levels.left, hub.levels.right)
        let db = DeckMath.decibels(peak)
        let clipping = hub.levels.clipLeft || hub.levels.clipRight
        let text: String
        let color: Color
        if !hub.meterOn {
            text = "Meters off"
            color = Theme.faint
        } else if clipping || db > -3 {
            text = "Too hot — turn Gain down"
            color = Theme.recordRed
        } else if db > -26 {
            text = "Good level"
            color = Theme.good
        } else if db > -55 {
            text = "Quiet — turn Gain up"
            color = Theme.warn
        } else {
            text = "Ready — sing or play to test"
            color = Theme.dim
        }
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(color)
        }
    }

    // MARK: Parts and takes (click any part to arm it)

    private var parts: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Your parts")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Text("Click a part to arm it · checked takes play in the mix")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.faint)
                }
                Spacer(minLength: 4)
                if !recording.recording.parts.contains(where: { $0.name.lowercased().contains("guitar") }) {
                    Button(action: { self.recording.addPart(named: "Acoustic Guitar") }) {
                        HStack(spacing: 4) {
                            Image(systemName: "guitars.fill").foregroundColor(Theme.accentGold)
                            Text("+ Guitar")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                    }
                    .disabled(hub.isRecording)
                    .help("Add and arm an Acoustic Guitar track (Yamaha MG10XU Port 3)")
                }
                Menu {
                    ForEach(["Acoustic Guitar", "Piano", "Bass", "Strings", "Other instrument"], id: \.self) { name in
                        Button(name) { self.recording.addPart(named: name) }
                    }
                    Divider()
                    Button("Drums on the pads") { self.recording.addPart(named: "Drums", drums: true) }
                        .disabled(!DrumKit.isAvailable)
                } label: {
                    Label("Add a part", systemImage: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.ink)
                }
                .menuStyle(BorderlessButtonMenuStyle())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous).fill(Theme.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous).stroke(Theme.strokeStrong, lineWidth: 1))
                .frame(width: 116)
                .disabled(hub.isRecording)
            }

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(recording.recording.parts) { part in
                        self.block(part)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func block(_ part: Part) -> some View {
        let isArmed = (recording.armed == part.id)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: part.isVocal ? "music.mic" : (part.isDrums ? "square.grid.2x2.fill" : "guitars.fill"))
                    .font(.system(size: 12.5))
                    .foregroundColor(isArmed ? Theme.accentGold : Theme.dim)
                    .frame(width: 18)
                Text(part.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Theme.ink)
                if isArmed {
                    Text("ARMED")
                        .font(.system(size: 9, weight: .heavy))
                        .tracking(0.8)
                        .foregroundColor(Theme.inkOnAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.accent))
                }
                Spacer(minLength: 4)
                StudioSlider(
                    value: Binding(get: { Double(part.level) }, set: { self.recording.setLevel(Float($0), part: part.id) }),
                    range: 0...1,
                    trackHeight: 4,
                    thumbSize: 12
                )
                .frame(width: 96)
                .help("How loud this part is in the song")

                Button(action: { self.recording.setMuted(!part.muted, part: part.id) }) {
                    Image(systemName: part.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 12.5))
                        .foregroundColor(part.muted ? Theme.recordRed : Theme.dim)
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
                        .foregroundColor(Theme.dim)
                }
                .menuStyle(BorderlessButtonMenuStyle())
                .frame(width: 26)
            }

            if let imported = part.imported {
                Text("Using file: \(imported)")
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.dim)
                    .padding(.leading, 26)
            } else if part.takes.isEmpty {
                Text(isArmed ? "No takes yet — press Record above." : "No takes yet.")
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.faint)
                    .padding(.leading, 26)
            } else {
                ForEach(Array(part.takes.enumerated()), id: \.element.id) { index, take in
                    HStack(spacing: 8) {
                        StudioCheckbox(
                            title: "",
                            isOn: Binding(get: { take.included }, set: { self.recording.setIncluded($0, take: take.id) })
                        )
                        Text("Take \(index + 1)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.ink)
                        Text("\(DeckMath.timeText(take.start)) – \(DeckMath.timeText(take.end))")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(Theme.dim)
                        Spacer(minLength: 0)
                        Button(action: { self.recording.audition(take: take.id) }) {
                            Image(systemName: "play.circle.fill").font(.system(size: 16))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .foregroundColor(Theme.accentGold)
                        .help("Play the song from just before this take")
                        Button(action: { self.recording.removeTake(take.id) }) {
                            Image(systemName: "trash").font(.system(size: 11.5))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .foregroundColor(Theme.faint)
                        .help("Move this take to the Trash")
                    }
                    .padding(.leading, 24)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isArmed ? Theme.surfaceRaised : Theme.surfaceWell)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isArmed ? Theme.accent.opacity(0.55) : Theme.stroke, lineWidth: isArmed ? 1.25 : 1)
        )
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
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Vocal polish").font(.system(size: 11, weight: .medium)).foregroundColor(Theme.dim)
                    StudioSegmented(
                        selection: Binding(get: { polish.preset }, set: { self.recording.setPolish(VocalPolish(preset: $0, reverb: polish.reverb, tune: polish.tune)) }),
                        items: polishItems
                    )
                    .frame(width: 264)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Room sound").font(.system(size: 11, weight: .medium)).foregroundColor(Theme.dim)
                    StudioSlider(
                        value: Binding(get: { Double(polish.reverb) }, set: { self.recording.setPolish(VocalPolish(preset: polish.preset, reverb: Float($0), tune: polish.tune)) }),
                        range: 0...1,
                        trackHeight: 4,
                        thumbSize: 13
                    )
                    .frame(width: 96)
                    .padding(.vertical, 5)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Timing").font(.system(size: 11, weight: .medium)).foregroundColor(Theme.dim)
                    StudioStepper(
                        value: Binding(get: { self.recording.recording.nudgeMs }, set: { self.recording.setNudge($0) }),
                        range: -500...500,
                        step: 5,
                        label: (recording.recording.nudgeMs > 0 ? "+" : "") + "\(recording.recording.nudgeMs) ms"
                    )
                    .help("If your recordings sound late against the music, go negative; if early, go positive")
                }
                Spacer(minLength: 0)
                StudioDropdown(
                    selection: Binding(get: { self.recording.recording.format }, set: { self.recording.setFormat($0) }),
                    options: formatOptions
                )
                .frame(width: 186)
                Button(action: { self.recording.export(title: self.session.blueprint?.title ?? self.recording.folder?.lastPathComponent ?? "Song") }) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down.fill")
                        Text("Save finished song").font(.system(size: 13, weight: .bold))
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(recording.isExporting || hub.isRecording)
                .help("Mixes everything you can hear now into one file. The metronome is left out.")
            }

            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text("Auto-Tune (\(bridge.config.key.title))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.dim)
                    StudioDropdown(
                        selection: Binding(
                            get: { polish.tune },
                            set: { self.recording.setPolish(VocalPolish(preset: polish.preset, reverb: polish.reverb, tune: $0)) }
                        ),
                        options: tuneOptions
                    )
                    .frame(width: 112)
                    .help("Snaps recorded vocal pitch toward \(bridge.config.key.title)")
                    if let bp = session.blueprint {
                        Button(action: {
                            let rec = VocalTuneStyle.recommended(for: bp)
                            self.recording.setPolish(VocalPolish(preset: rec.polish, reverb: rec.reverb, tune: rec.tune))
                        }) {
                            HStack(spacing: 3) {
                                Image(systemName: "sparkles").foregroundColor(Theme.accentGold)
                                Text("Match Mood")
                            }
                            .font(.system(size: 11, weight: .semibold))
                        }
                        .help("Matches Auto-Tune, vocal polish, and room sound to \(bp.title)'s mood")
                    }
                }

                Rectangle().fill(Theme.strokeStrong).frame(width: 1, height: 16)

                HStack(spacing: 6) {
                    Image(systemName: "guitars.fill").font(.system(size: 11)).foregroundColor(Theme.accentGold)
                    Text("Guitar Tone")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Theme.dim)
                    StudioDropdown(
                        selection: Binding(
                            get: { self.recording.recording.guitarTone },
                            set: { self.recording.setGuitarTone($0) }
                        ),
                        options: guitarToneOptions
                    )
                    .frame(width: 132)
                    .help("Transforms acoustic piezo guitar into Clean Electric, Blues Crunch, Rock Drive, or Dreamy")
                    StudioCheckbox(
                        title: "Live Amp",
                        isOn: Binding(get: { self.hub.guitarMonitorOn }, set: { self.hub.setGuitarMonitor(on: $0) })
                    )
                    .help("Hear the selected electric guitar tone live as you play (use headphones on MG10XU)")
                }

                Spacer(minLength: 0)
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
        case .idle: return StatusText(kind: .idle, text: "What you hear is what is saved: levels, muted tracks, guide singer and key all carry over.")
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

    private static let guideItems: [StudioSegmented<KaraokeMode>.Item] = [
        StudioSegmented.Item(.full, "Full"),
        StudioSegmented.Item(.practice, "Quiet"),
        StudioSegmented.Item(.karaoke, "Off"),
    ]

    var body: some View {
        Card {
            HStack(spacing: 12) {
                Button(action: { self.recording.toggleRecording() }) {
                    Image(systemName: hub.isRecording ? "stop.fill" : "circle.fill")
                        .font(.system(size: hub.isRecording ? 17 : 20))
                        .foregroundColor(.white)
                        .frame(width: 48, height: 48)
                        .background(
                            Circle()
                                .fill(Theme.recordRed)
                                .shadow(color: Theme.recordRed.opacity(0.45), radius: 8, x: 0, y: 2)
                        )
                        .overlay(Circle().stroke(Color.white.opacity(hub.isRecording ? 0.9 : 0.25), lineWidth: 2))
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(!recording.canRecord)
                .opacity(recording.canRecord ? 1 : 0.4)
                .help(hub.isRecording ? "Stop and keep this take (R)" : "Record from here with a bar of run-up (R)")

                Button(action: { self.hub.restart(playing: false) }) {
                    Image(systemName: "backward.end.fill").font(.system(size: 13))
                }
                .buttonStyle(RoundButtonStyle(size: 36))
                .help("Back to the start")

                Button(action: { self.hub.skip(by: -10) }) {
                    Image(systemName: "gobackward.10").font(.system(size: 15))
                }
                .buttonStyle(RoundButtonStyle(size: 36))
                .help("Back 10 seconds (←)")

                Button(action: { self.hub.togglePlay() }) {
                    Image(systemName: hub.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 16))
                }
                .buttonStyle(RoundButtonStyle(size: 42))
                .disabled(!hub.canPlay && hub.extras.isEmpty)
                .help(hub.isPlaying ? "Pause (Space)" : "Listen (Space)")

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
                .disabled(hub.duration == 0 || hub.isRecording)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Guide singer").font(.system(size: 10.5, weight: .medium)).foregroundColor(Theme.dim)
                    StudioSegmented(
                        selection: Binding(get: { self.hub.mode }, set: { self.hub.setMode($0) }),
                        items: RecordTransport.guideItems
                    )
                    .frame(width: 174)
                    .help("How loud the AI singer is, while recording and in the saved song")
                }
            }
        }
    }
}
