import AppKit
import StudioBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// Modal sheet for turning your voice (beatboxing or humming) into a playable Drum or Instrument stem,
/// previewing it as a loop, exporting MIDI for Ableton/P-125, and adding it non-destructively to the Mix.
struct VoiceToStemSheet: View {
    @ObservedObject var voice: VoiceToStemSession
    @ObservedObject var hub: AudioHub
    let songName: String
    let songKey: MusicalKey
    @Binding var isPresented: Bool

    @State private var targetSlot: Int = 1
    @State private var addedMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            modePicker
            recordCard
            if voice.hasTake || voice.isProcessing {
                controlsCard
                patternPreviewCard
            }
            if let error = voice.error {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Theme.warn)
                    Text(error).font(.system(size: 12)).foregroundColor(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.warn.opacity(0.12)))
            }
            if let added = addedMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.good)
                    Text(added).font(.system(size: 12, weight: .medium)).foregroundColor(Theme.ink)
                    Spacer()
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.good.opacity(0.14)))
            }
            Spacer(minLength: 0)
            footer
        }
        .padding(18)
        .frame(width: 720, height: 640)
        .background(Theme.background.edgesIgnoringSafeArea(.all))
        .onAppear {
            self.targetSlot = self.voice.defaultMixSlot
        }
        .onDisappear {
            self.voice.stopPreview()
            if self.voice.isRecording {
                self.voice.stopRecording(bpm: self.hub.bpm, key: self.songKey)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Theme.accentGold)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Voice to Stem")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Text("Turn a beatbox rhythm or hummed tune into a loopable stem (\(hub.bpm) BPM · \(songKey.title))")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.dim)
                }
            }
            Spacer()
            Button("Done") {
                self.voice.stopPreview()
                self.isPresented = false
            }
        }
    }

    // MARK: - Mode Picker

    private var modePicker: some View {
        HStack(spacing: 8) {
            ForEach(VoiceStemMode.allCases, id: \.self) { m in
                let selected = voice.mode == m
                Button(action: {
                    guard self.voice.mode != m else { return }
                    self.voice.mode = m
                    self.targetSlot = self.voice.defaultMixSlot
                    if m == .melody {
                        self.voice.octaveShift = self.voice.instrument.defaultOctaveShift
                    }
                    self.addedMessage = nil
                    if self.voice.hasTake {
                        self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                    }
                }) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: m == .beatbox ? "circle.grid.2x2.fill" : "pianokeys")
                                .foregroundColor(selected ? Theme.accentGold : Theme.dim)
                            Text(m.title)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(selected ? Theme.ink : Theme.dim)
                        }
                        Text(m.subtitle)
                            .font(.system(size: 11))
                            .foregroundColor(selected ? Theme.dim : Theme.faint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(selected ? Theme.accent.opacity(0.20) : Theme.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(selected ? Theme.accent.opacity(0.65) : Theme.stroke, lineWidth: 1)
                    )
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(voice.isRecording)
            }
        }
    }

    // MARK: - Record Voice Card

    private var recordCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Button(action: toggleRecord) {
                        HStack(spacing: 7) {
                            Image(systemName: voice.isRecording ? "stop.fill" : "mic.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text(voice.isRecording ? "Stop Recording" : (voice.hasTake ? "Record New Take" : "Record Voice"))
                                .font(.system(size: 13, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(voice.isRecording ? Theme.recordRed : Theme.accent)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(voice.isProcessing)

                    if voice.isRecording {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Theme.recordRed)
                                .frame(width: 8, height: 8)
                            Text(formatTime(voice.recordingSeconds))
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundColor(Theme.ink)
                            levelBar(level: voice.inputLevel)
                                .frame(width: 140, height: 10)
                        }
                    } else if voice.isProcessing {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(voice.status.isEmpty ? "Working…" : voice.status)
                                .font(.system(size: 12))
                                .foregroundColor(Theme.dim)
                        }
                    } else if !voice.status.isEmpty {
                        Text(voice.status)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Theme.ink)
                    } else {
                        Text(voice.mode == .beatbox
                             ? "Tip: Say \"boom\" for kick, \"kah\" for snare, \"tss\" for hi-hat."
                             : "Tip: Hum or sing \"la / doo\" steadily — notes will snap cleanly to \(songKey.title).")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.dim)
                    }

                    Spacer(minLength: 0)

                    Button("Import Voice File…") {
                        self.pickVoiceFile()
                    }
                    .disabled(voice.isRecording || voice.isProcessing)
                    .help("Convert an existing WAV, M4A, or MP3 voice memo into a stem")
                }

                HStack(spacing: 10) {
                    Text("Mic Boost").font(.system(size: 11.5, weight: .semibold)).foregroundColor(Theme.dim)
                    StudioSlider(
                        value: Binding(
                            get: { Double(self.voice.micBoost) },
                            set: { val in
                                self.voice.micBoost = Float(val)
                                if self.voice.hasTake && !self.voice.isRecording {
                                    self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                                }
                            }
                        ),
                        range: 1.0...4.0,
                        trackHeight: 4,
                        thumbSize: 12
                    )
                    .frame(width: 140)
                    Text(String(format: "%.1f×", voice.micBoost))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.ink)
                        .frame(width: 34, alignment: .leading)
                    Text("Raises quiet vocal hits & humming without clipping")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.faint)
                    Spacer()
                }
            }
        }
    }

    private func levelBar(level: Float) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Theme.surfaceWell)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(level > 0.85 ? Theme.recordRed : Theme.accentGold)
                    .frame(width: max(4, geo.size.width * CGFloat(min(max(level, 0), 1))))
            }
        }
    }

    // MARK: - Tweak Controls Card

    private var controlsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                if voice.mode == .beatbox {
                    HStack(spacing: 14) {
                        HStack(spacing: 6) {
                            Text("Drum Kit").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
                            StudioDropdown(
                                selection: Binding(
                                    get: { self.voice.drumKit },
                                    set: { val in
                                        self.voice.drumKit = val
                                        self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                                    }
                                ),
                                options: DrumKit.kits.map { StudioDropdown.Option(value: $0.program, label: $0.name) }
                            )
                            .frame(width: 130)
                        }

                        quantizePicker
                        loopPicker
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 10) {
                        Text("Hit Sensitivity").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
                        StudioSlider(
                            value: Binding(
                                get: { Double(self.voice.sensitivity) },
                                set: { val in
                                    self.voice.sensitivity = Float(val)
                                    self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                                }
                            ),
                            range: 0.15...0.95,
                            trackHeight: 4,
                            thumbSize: 12
                        )
                        .frame(width: 160)
                        Text(voice.sensitivity > 0.7 ? "High (picks up soft hits)" : (voice.sensitivity < 0.35 ? "Strict (loud hits only)" : "Balanced"))
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.dim)
                        Spacer()
                    }
                } else {
                    HStack(spacing: 14) {
                        HStack(spacing: 6) {
                            Text("Instrument").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
                            StudioDropdown(
                                selection: Binding(
                                    get: { self.voice.instrument },
                                    set: { inst in
                                        self.voice.instrument = inst
                                        self.voice.octaveShift = inst.defaultOctaveShift
                                        self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                                    }
                                ),
                                options: MelodicInstrument.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
                            )
                            .frame(width: 150)
                        }

                        quantizePicker
                        loopPicker
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 16) {
                        StudioCheckbox(
                            title: "Snap to \(songKey.title)",
                            isOn: Binding(
                                get: { self.voice.snapToKey },
                                set: { val in
                                    self.voice.snapToKey = val
                                    self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                                }
                            )
                        )
                        StudioCheckbox(
                            title: "Add piano chords",
                            isOn: Binding(
                                get: { self.voice.addChords },
                                set: { val in
                                    self.voice.addChords = val
                                    self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                                }
                            )
                        )
                        HStack(spacing: 6) {
                            Text("Octave").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
                            StudioDropdown(
                                selection: Binding(
                                    get: { self.voice.octaveShift },
                                    set: { val in
                                        self.voice.octaveShift = val
                                        self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                                    }
                                ),
                                options: [
                                    StudioDropdown.Option(value: -1, label: "-1 (Low)"),
                                    StudioDropdown.Option(value: 0, label: "0 (Normal)"),
                                    StudioDropdown.Option(value: 1, label: "+1 (High)"),
                                ]
                            )
                            .frame(width: 112)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var quantizePicker: some View {
        HStack(spacing: 6) {
            Text("Snap").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
            StudioDropdown(
                selection: Binding(
                    get: { self.voice.quantize },
                    set: { val in
                        self.voice.quantize = val
                        self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                    }
                ),
                options: QuantizeGrid.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
            )
            .frame(width: 102)
        }
    }

    private var loopPicker: some View {
        HStack(spacing: 6) {
            Text("Repeat").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
            StudioDropdown(
                selection: Binding(
                    get: { self.voice.loopRepeat },
                    set: { val in
                        self.voice.loopRepeat = val
                        self.voice.reRender(bpm: self.hub.bpm, key: self.songKey)
                    }
                ),
                options: [
                    StudioDropdown.Option(value: 1, label: "1×"),
                    StudioDropdown.Option(value: 2, label: "2×"),
                    StudioDropdown.Option(value: 4, label: "4×"),
                ]
            )
            .frame(width: 68)
        }
    }

    // MARK: - Visual Pattern Preview

    private var patternPreviewCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(voice.mode == .beatbox ? "Detected Drum Pattern" : "Detected Melody Notes")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.dim)
                    Spacer()
                    if voice.mode == .beatbox {
                        Text("Click any hit to change drum · Right-click to pick or remove")
                            .font(.system(size: 10.5))
                            .foregroundColor(Theme.faint)
                    }
                }

                if voice.mode == .beatbox {
                    drumLanePreview
                } else {
                    melodyPreview
                }
            }
        }
    }

    private var drumLanePreview: some View {
        let dur = max(voice.analysis.duration, 0.5)
        let lanes: [(label: String, pads: [Int], color: Color)] = [
            ("Hat", [2, 3], Theme.accentGold),
            ("Clap", [8], Theme.yamahaBlue),
            ("Snare", [1], Theme.accent),
            ("Tom", [5], Theme.accentWarm),
            ("Kick", [0], Theme.good),
        ]
        return VStack(spacing: 5) {
            ForEach(lanes, id: \.label) { lane in
                HStack(spacing: 8) {
                    Text(lane.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.dim)
                        .frame(width: 44, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Theme.surfaceWell)
                            ForEach(Array(voice.analysis.drumHits.enumerated()), id: \.offset) { idx, hit in
                                if lane.pads.contains(hit.pad) {
                                    let x = CGFloat(min(max(hit.time / dur, 0), 0.98)) * max(1, geo.size.width - 11)
                                    Button(action: {
                                        self.voice.cycleDrumHit(at: idx, bpm: self.hub.bpm)
                                    }) {
                                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                                            .fill(hit.pad == 3 ? lane.color.opacity(0.65) : lane.color)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                                    .stroke(Color.white.opacity(0.25), lineWidth: 0.75)
                                            )
                                            .frame(width: 11, height: 14)
                                    }
                                    .buttonStyle(PlainButtonStyle())
                                    .offset(x: x)
                                    .help("Click to cycle drum sound, or right-click to choose / remove")
                                    .contextMenu {
                                        ForEach(VoiceToStem.beatboxPads, id: \.pad) { option in
                                            Button(option.pad == hit.pad ? "✓ \(option.label)" : option.label) {
                                                self.voice.setDrumHitPad(at: idx, pad: option.pad, bpm: self.hub.bpm)
                                            }
                                        }
                                        Divider()
                                        Button("Remove hit") {
                                            self.voice.removeDrumHit(at: idx, bpm: self.hub.bpm)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: 17)
                }
            }
        }
    }

    private var melodyPreview: some View {
        let notes = voice.analysis.melodyNotes
        let dur = max(voice.analysis.duration, 0.5)
        let minNote = Int(notes.map { $0.midiNote }.min() ?? 48)
        let maxNote = max(minNote + 12, Int(notes.map { $0.midiNote }.max() ?? 72))
        let span = max(1, maxNote - minNote)

        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.surfaceWell)
                    ForEach(notes) { note in
                        let x = CGFloat(min(max(note.start / dur, 0), 0.98)) * geo.size.width
                        let w = max(8, CGFloat(note.duration / dur) * geo.size.width)
                        let normY = 1.0 - Double(Int(note.midiNote) - minNote) / Double(span)
                        let y = CGFloat(normY) * max(1, geo.size.height - 14)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Theme.accentGold)
                            .frame(width: min(w, geo.size.width - x), height: 10)
                            .offset(x: x, y: y + 2)
                    }
                }
            }
            .frame(height: 62)

            if !notes.isEmpty {
                let previewText = notes.prefix(18).map { $0.noteName }.joined(separator: " · ")
                Text(notes.count > 18 ? previewText + " …" : previewText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Theme.dim)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Footer Actions

    private var footer: some View {
        HStack(spacing: 10) {
            Button(action: { self.voice.togglePreview() }) {
                HStack(spacing: 6) {
                    Image(systemName: voice.isPreviewing ? "stop.fill" : "play.fill")
                    Text(voice.isPreviewing ? "Stop Preview" : "Play Loop Preview")
                        .font(.system(size: 12.5, weight: .semibold))
                }
            }
            .disabled(voice.renderedURL == nil || voice.isProcessing || voice.isRecording)

            Button("Save MIDI…") {
                self.exportMIDI()
            }
            .disabled(voice.renderedURL == nil || voice.isProcessing || voice.isRecording)
            .help("Export a .mid file to drag into Ableton Live or play on your Yamaha P-125")

            Spacer()

            HStack(spacing: 6) {
                Text("Add to").font(.system(size: 12)).foregroundColor(Theme.dim).fixedSize(horizontal: true, vertical: false)
                StudioDropdown(
                    selection: $targetSlot,
                    options: [
                        StudioDropdown.Option(value: 0, label: "Backing track"),
                        StudioDropdown.Option(value: 1, label: "Rhythm / drums"),
                    ]
                )
                .frame(width: 136)
            }

            Button(action: addStemToMix) {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                    Text("Add to Mix & Save")
                        .font(.system(size: 12.5, weight: .bold))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(voice.renderedURL == nil || voice.isProcessing || voice.isRecording)
        }
    }

    // MARK: - Actions

    private func toggleRecord() {
        addedMessage = nil
        if voice.isRecording {
            voice.stopRecording(bpm: hub.bpm, key: songKey)
        } else {
            voice.startRecording(inputDeviceID: hub.resolvedInputDeviceID)
        }
    }

    private func pickVoiceFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Analyze Voice"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addedMessage = nil
        voice.importVoiceFile(url, bpm: hub.bpm, key: songKey)
    }

    private func exportMIDI() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.midi]
        let defaultName = voice.mode == .beatbox ? "Voice Drums.mid" : "Voice \(voice.instrument.title).mid"
        panel.nameFieldStringValue = defaultName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try voice.writeCurrentMIDI(to: url, bpm: hub.bpm)
            addedMessage = "Saved MIDI to \(url.lastPathComponent)."
        } catch {
            addedMessage = nil
        }
    }

    private func addStemToMix() {
        do {
            let savedURL = try voice.saveStem(songName: songName, bpm: hub.bpm)
            hub.addLayer(savedURL, into: targetSlot, muteExisting: false)
            addedMessage = "Added \(savedURL.deletingPathExtension().lastPathComponent) to Mix & saved in Documents/studiobridge-ai/stems."
        } catch {
            addedMessage = nil
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
