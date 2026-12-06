import AppKit
import StudioBridgeCore
import SwiftUI

/// Create: pick a song vibe, generate an original song idea, audition chords, and make the music.
/// Account setup lives in Studio Settings so this screen stays focused on songwriting.
struct SongView: View {
    @ObservedObject var session: SongSession
    @ObservedObject var chords: ChordPlayer
    @ObservedObject var splitter: SplitterSession
    let bridge: BridgeController
    let hub: AudioHub
    var onOpenSettings: () -> Void = {}

    @StateObject private var hookRecorder = HookRecorder()
    @State private var showMore = false
    @State private var playNote: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !session.hasKey {
                    setupBanner
                }
                inspirationCard
                if let blueprint = session.blueprint {
                    blueprintCard(blueprint)
                }
            }
            .padding(.trailing, 4)
        }
    }

    // MARK: First-time OpenRouter setup banner (hidden once signed in)

    private var setupBanner: some View {
        Card {
            HStack(spacing: 12) {
                Image(systemName: "key.fill")
                    .font(.system(size: 14))
                    .foregroundColor(Theme.warn)
                Text("Sign in with OpenRouter to generate original song ideas, lyrics, and music.")
                    .font(.system(size: 12.5))
                    .foregroundColor(Theme.ink)
                Spacer()
                Button(action: {
                    self.session.signInWithOpenRouter { url in NSWorkspace.shared.open(url) }
                }) {
                    Text("Sign in with OpenRouter").font(.system(size: 12.5, weight: .bold))
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(session.isWorking)
                Button("Settings") { self.onOpenSettings() }
            }
        }
    }

    // MARK: Song inspiration + Create button

    private var inspirationCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Start a new song")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Spacer()
                    Text("Style reference & instrument hook — your song is 100% original")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.faint)
                }

                HStack(spacing: 8) {
                    StudioTextField(
                        placeholder: "Optional style reference (e.g. Dreams Fleetwood Mac) — or record a hook below",
                        text: $session.query,
                        icon: "magnifyingglass",
                        onCommit: { self.session.search() }
                    )
                    Button("Find") { self.session.search() }
                        .disabled(session.isWorking)
                }

                // Instrument Hook Hint (Piano, Drums, or Guitar) — solo or combined with style reference
                instrumentHookBar

                ForEach(session.matches) { match in
                    HStack(spacing: 8) {
                        Image(systemName: self.session.selected == match ? "largecircle.fill.circle" : "circle")
                            .foregroundColor(self.session.selected == match ? Theme.accentGold : Theme.faint)
                        Text(match.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.ink)
                        Text(match.summary)
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.dim)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { self.session.select(match) }
                }

                if !session.matches.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: session.selected == nil ? "largecircle.fill.circle" : "circle")
                            .foregroundColor(session.selected == nil ? Theme.accentGold : Theme.faint)
                        Text("None of these: use exactly what I typed")
                            .font(.system(size: 12.5))
                            .foregroundColor(Theme.ink)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { self.session.useTypedText() }
                }

                HStack(spacing: 10) {
                    Text("About")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.dim)
                        .frame(width: 40, alignment: .leading)
                    StudioTextField(
                        placeholder: "What should your song be about? (optional)",
                        text: $session.theme
                    )
                    StudioDropdown(
                        selection: $session.lyricAngle,
                        options: LyricStyleAngle.allCases.map {
                            StudioDropdown.Option(value: $0, label: $0.title)
                        }
                    )
                    .frame(width: 158)
                    .help("Choose the hit-songwriting category / lyrical angle")
                    Button(action: {
                        self.session.createBlueprint()
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                            Text("Create song idea").font(.system(size: 13, weight: .bold))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(session.isWorking || !session.canCreateBlueprint || !session.hasKey)
                }

                if session.isWorking || hasVisibleStatus {
                    HStack(spacing: 10) {
                        if session.isWorking {
                            ProgressView().controlSize(.small)
                            Button("Cancel") { self.session.cancel() }
                        }
                        statusText
                        Spacer()
                    }
                }
            }
        }
    }

    // MARK: Instrument Hook Hint (Piano / Drums / Guitar)

    private var instrumentHookBar: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Theme.accentGold)
                    Text("Hook Hint")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.ink)
                }
                .frame(width: 82, alignment: .leading)

                StudioSegmented(
                    selection: $hookRecorder.selectedInstrument,
                    items: HookInstrument.allCases.map {
                        StudioSegmented.Item($0, $0.title, icon: $0.icon)
                    }
                )
                .frame(width: 334)
                .disabled(hookRecorder.isRecording)

                if hookRecorder.isRecording {
                    Button(action: { self.hookRecorder.stopRecording() }) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 7, height: 7)
                            Text(String(format: "Stop Hook · %.1fs", hookRecorder.elapsedSeconds))
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Theme.recordRed))
                        .shadow(color: Theme.recordRed.opacity(0.45), radius: 6, x: 0, y: 1)
                    }
                    .buttonStyle(PlainButtonStyle())
                } else {
                    Button(action: {
                        let bpm = self.session.blueprint?.bpm ?? 100
                        self.hookRecorder.startRecording(bridge: self.bridge, hub: self.hub, fallbackBPM: bpm) { hook in
                            self.session.recordedHook = hook
                        }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "record.circle")
                                .foregroundColor(Theme.recordRed)
                            Text(session.recordedHook == nil ? "Record \(hookRecorder.selectedInstrument.title) Hook" : "Re-record Hook")
                        }
                    }
                    .disabled(session.isWorking)
                }

                Spacer()

                if hookRecorder.isRecording {
                    if hookRecorder.selectedInstrument == .guitar || hookRecorder.selectedInstrument == .beatbox {
                        // Compact live guitar input meter
                        HStack(spacing: 5) {
                            Text("In")
                                .font(.system(size: 10.5))
                                .foregroundColor(Theme.dim)
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Theme.surfaceWell)
                                    Capsule()
                                        .fill(Theme.warmBarGradient)
                                        .frame(width: max(4, g.size.width * CGFloat(hookRecorder.inputLevel)))
                                }
                            }
                            .frame(width: 64, height: 6)
                        }
                    } else {
                        Text("\(hookRecorder.capturedCount) \(hookRecorder.selectedInstrument == .drums ? "hits" : "notes") captured")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.accentGold)
                    }
                } else if session.recordedHook == nil {
                    Text("Optional — play a riff or beat solo or with a reference above")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.faint)
                        .lineLimit(1)
                }
            }

            if hookRecorder.isRecording {
                Text(hookRecorder.selectedInstrument.promptHint)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                if hookRecorder.selectedInstrument == .drums {
                    quickHookDrumPads
                }
            } else if let hook = session.recordedHook {
                recordedHookCard(hook)
            }

            if let err = hookRecorder.error {
                Text(err)
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.recordRed)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.surfaceWell.opacity(0.68))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(hookRecorder.isRecording ? Theme.recordRed.opacity(0.65) : Theme.stroke, lineWidth: 1)
        )
    }

    private func recordedHookCard(_ hook: RecordedHook) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.good)
                Text(hook.summary)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                if hook.audioURL != nil {
                    Button(action: { self.hookRecorder.togglePreview(url: hook.audioURL) }) {
                        HStack(spacing: 4) {
                            Image(systemName: hookRecorder.isPreviewing ? "stop.fill" : "play.fill")
                                .font(.system(size: 9.5))
                            Text(hookRecorder.isPreviewing ? "Stop" : "Preview")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(hookRecorder.isPreviewing ? Theme.inkOnAccent : Theme.accentGold)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(hookRecorder.isPreviewing ? Theme.accentGold : Theme.surfaceWell))
                        .overlay(Capsule().stroke(Theme.accentGold.opacity(0.45), lineWidth: 1))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help("Listen back to your exact recorded hook")
                }
                Button(action: {
                    self.hookRecorder.stopPreview()
                    self.session.recordedHook = nil
                }) {
                    HStack(spacing: 3) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Clear")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundColor(Theme.dim)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.surfaceWell))
                    .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
                }
                .buttonStyle(PlainButtonStyle())
            }

            HStack(spacing: 8) {
                Text("Use hook as")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.dim)
                hookModePicker(for: hook)
                Spacer()
                if hook.usageMode.includesActualAudio && hook.audioURL != nil {
                    Button(action: { self.bridge.layerActualHookIfPresent(into: self.hub) }) {
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack.3d.up.fill")
                                .font(.system(size: 9.5))
                            Text("Layer into Stems now")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(Theme.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Theme.surfaceWell))
                        .overlay(Capsule().stroke(Theme.strokeStrong, lineWidth: 1))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help("Add your actual recorded hook as a live stem layer on 2 Stems right now")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.accent.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.accentGold.opacity(0.45), lineWidth: 1)
        )
    }

    private var quickHookDrumPads: some View {
        let pads: [(Int, String)] = [(0, "Kick"), (1, "Snare"), (2, "Hi-Hat"), (3, "Open Hat"), (4, "Clap"), (5, "Tom")]
        return HStack(spacing: 6) {
            ForEach(pads, id: \.0) { item in
                Button(action: { self.bridge.tapPad(item.0) }) {
                    Text(item.1)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.surfaceRaised))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Theme.accentGold.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }

    private func hookModePicker(for hook: RecordedHook) -> some View {
        HStack(spacing: 4) {
            ForEach(HookUsageMode.allCases) { mode in
                let selected = hook.usageMode == mode
                Button(action: {
                    var updated = hook
                    updated.usageMode = mode
                    self.session.recordedHook = updated
                }) {
                    Text(mode.title)
                        .font(.system(size: 10.5, weight: selected ? .bold : .medium))
                        .foregroundColor(selected ? Theme.inkOnAccent : Theme.dim)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(selected ? Theme.accentGold : Theme.surfaceWell))
                        .overlay(Capsule().stroke(selected ? Color.white.opacity(0.28) : Theme.stroke, lineWidth: 1))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
    }

    private var hasVisibleStatus: Bool {
        if case .idle = session.status { return false }
        return true
    }

    private var statusText: some View {
        switch session.status {
        case .idle:
            return StatusText(kind: .idle, text: "")
        case let .working(text):
            return StatusText(kind: .working, text: text)
        case let .failed(text):
            return StatusText(kind: .failed, text: text)
        case let .done(text):
            return StatusText(kind: .done, text: text)
        }
    }

    // MARK: Blueprint

    private func blueprintCard(_ blueprint: VibeBlueprint) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    Text(blueprint.title)
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .foregroundColor(Theme.ink)
                    Text("\(blueprint.bpm) BPM  ·  \(blueprint.key.title)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.accentGold)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Theme.surfaceWell))
                        .overlay(Capsule().stroke(Theme.accent.opacity(0.35), lineWidth: 1))
                    Spacer()
                }

                if !blueprint.groove.isEmpty {
                    Text(blueprint.groove)
                        .font(.system(size: 13))
                        .foregroundColor(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !blueprint.chords.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(blueprint.chords.enumerated()), id: \.offset) { index, chord in
                                let playing = (self.chords.playingIndex == index)
                                VStack(spacing: 3) {
                                    Text(chord.symbol)
                                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                                        .foregroundColor(playing ? Theme.inkOnAccent : Theme.ink)
                                    Text(self.beatsText(chord.beats))
                                        .font(.system(size: 10.5))
                                        .foregroundColor(playing ? Theme.inkOnAccent.opacity(0.75) : Theme.dim)
                                }
                                .frame(minWidth: 68)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 10)
                                .background(
                                    Group {
                                        if playing {
                                            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.warmBarGradient)
                                        } else {
                                            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceWell)
                                        }
                                    }
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(playing ? Theme.accentGold : Theme.strokeStrong, lineWidth: 1)
                                )
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Button("Play on piano") { self.play(blueprint, on: .piano) }
                        Button("Play in Ableton") { self.play(blueprint, on: .live) }
                        Button("Stop") { self.chords.stop() }
                            .disabled(chords.playingIndex == nil)
                        if let url = session.chordsFile {
                            HStack(spacing: 5) {
                                Image(systemName: "pianokeys")
                                    .foregroundColor(Theme.accentGold)
                                Text(url.lastPathComponent)
                                    .foregroundColor(Theme.ink)
                            }
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5.5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.accent.opacity(0.18)))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Theme.accent.opacity(0.4), lineWidth: 1))
                            .onDrag { NSItemProvider(object: url as NSURL) }
                            .help("Drag onto a MIDI track in Ableton Live")
                        }
                        if let note = playNote {
                            Text(note).font(.system(size: 11.5)).foregroundColor(Theme.warn)
                        }
                        Spacer()
                    }
                }

                StudioDivider()

                // Primary music generation action + collapsible advanced options
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Button(action: { self.session.generateMusic(.song, thenSplit: true) }) {
                            HStack(spacing: 7) {
                                Image(systemName: "wand.and.stars")
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Make my song").font(.system(size: 13.5, weight: .bold))
                                    Text("generates backing + guide singer, splits stems & times lyrics · ~$0.08")
                                        .font(.system(size: 10))
                                        .foregroundColor(Theme.inkOnAccent.opacity(0.78))
                                }
                            }
                            .padding(.vertical, 2)
                            .padding(.horizontal, 4)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(session.isWorking || splitter.isWorking || !session.hasKey || !splitter.isConfigured)
                        .help(splitter.isConfigured
                              ? "Generates the song, then splits it so the guide vocal can be turned down or off"
                              : "Set up the local splitter in Studio Settings first")

                        self.splitStatus
                        Spacer(minLength: 0)

                        Button(action: { self.showMore.toggle() }) {
                            HStack(spacing: 5) {
                                Text(showMore ? "Less options" : "More options")
                                Image(systemName: showMore ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                        }
                    }

                    if showMore {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text("Or generate one clip:")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(Theme.dim)
                                ForEach(MusicGenerator.Kind.allCases, id: \.self) { kind in
                                    Button(action: { self.session.generateMusic(kind) }) {
                                        HStack(spacing: 5) {
                                            Text(kind.title).font(.system(size: 12, weight: .semibold))
                                            Text(kind.priceHint).font(.system(size: 10.5)).foregroundColor(Theme.dim)
                                        }
                                    }
                                    .disabled(self.session.isWorking || !self.session.hasKey)
                                }
                                Spacer()
                            }

                            if let notes = blueprint.styleNotes, !notes.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("STYLE NOTES")
                                        .font(.system(size: 10, weight: .bold))
                                        .tracking(1.1)
                                        .foregroundColor(Theme.faint)
                                    Text(notes)
                                        .font(.system(size: 12))
                                        .foregroundColor(Theme.dim)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            if !blueprint.musicPrompt.isEmpty {
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("AI MUSIC PROMPT")
                                            .font(.system(size: 10, weight: .bold))
                                            .tracking(1.1)
                                            .foregroundColor(Theme.faint)
                                        Text(blueprint.musicPrompt)
                                            .font(.system(size: 12))
                                            .foregroundColor(Theme.dim)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer()
                                    Button("Copy") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(blueprint.musicPrompt, forType: .string)
                                    }
                                }
                            }
                        }
                        .padding(11)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surfaceWell))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
                    }
                }
            }
        }
    }

    /// Progress of the split that follows a generated song.
    private var splitStatus: some View {
        switch splitter.status {
        case .idle: return StatusText(kind: .idle, text: "")
        case let .working(text): return StatusText(kind: .working, text: text)
        case let .failed(text): return StatusText(kind: .failed, text: text)
        case let .done(text): return StatusText(kind: .done, text: text)
        }
    }

    private func beatsText(_ beats: Double) -> String {
        let whole = beats == beats.rounded()
        return (whole ? "\(Int(beats))" : String(format: "%.1f", beats)) + (beats == 1 ? " beat" : " beats")
    }

    private func play(_ blueprint: VibeBlueprint, on target: ChordPlayer.Target) {
        let started = chords.play(blueprint.chords, bpm: blueprint.bpm, target: target)
        playNote = started ? nil : "The piano is not connected."
    }
}

/// A searchable list of OpenRouter's text models.
struct ModelPicker: View {
    @ObservedObject var session: SongSession
    @Binding var isPresented: Bool
    @State private var filter = ""
    @State private var freeOnly = true

    var body: some View {
        let shown = ModelCatalog.filter(session.models, text: filter, freeOnly: freeOnly)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                StudioTextField(placeholder: "Filter by name, e.g. gemma", text: $filter, icon: "magnifyingglass")
                StudioCheckbox(title: "Free only", isOn: $freeOnly)
                Button(action: { self.session.loadModels(force: true) }) {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(session.modelsLoading)
                .help("Reload the list")
            }
            if session.modelsLoading {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Loading models…").foregroundColor(Theme.dim)
                }
            } else if let error = session.modelsError {
                Text(error).foregroundColor(Theme.recordRed).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(shown.count) of \(session.models.count) models")
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.dim)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { model in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Theme.accentGold)
                                .opacity(model.id == self.session.model ? 1 : 0)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(model.name).font(.system(size: 13)).foregroundColor(Theme.ink)
                                Text(model.id).font(.system(size: 10, design: .monospaced)).foregroundColor(Theme.dim)
                            }
                            Spacer()
                            if model.isFree {
                                Text("FREE")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(Theme.good)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.good.opacity(0.18)))
                            }
                        }
                        .padding(.vertical, 5)
                        .padding(.horizontal, 6)
                        .background(model.id == self.session.model ? Theme.accent.opacity(0.18) : Color.clear)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            self.session.setModel(model.id)
                            self.isPresented = false
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 460, height: 380)
        .background(Theme.surface)
    }
}
