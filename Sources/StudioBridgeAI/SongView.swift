import AppKit
import StudioBridgeCore
import SwiftUI

/// Create: pick a song vibe, generate an original song idea, audition chords, and make the music.
/// Account setup lives in Studio Settings so this screen stays focused on songwriting.
struct SongView: View {
    @ObservedObject var session: SongSession
    @ObservedObject var chords: ChordPlayer
    @ObservedObject var splitter: SplitterSession
    var onOpenSettings: () -> Void = {}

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
                    Text("Style reference only — your chords, words & title are original")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.faint)
                }

                HStack(spacing: 8) {
                    StudioTextField(
                        placeholder: "Pick a song you like the feel of (e.g. Dreams Fleetwood Mac)",
                        text: $session.query,
                        icon: "magnifyingglass",
                        onCommit: { self.session.search() }
                    )
                    Button("Find") { self.session.search() }
                        .disabled(session.isWorking)
                }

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
                    Button(action: {
                        self.session.createBlueprint()
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                            Text("Create song idea").font(.system(size: 13, weight: .bold))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(session.isWorking || session.reference == nil || !session.hasKey)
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
