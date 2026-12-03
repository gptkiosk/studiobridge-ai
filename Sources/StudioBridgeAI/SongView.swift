import AppKit
import StudioBridgeCore
import SwiftUI

/// "Inspired By": pick a reference song, get an original starting point, audition its chords.
struct SongView: View {
    @ObservedObject var session: SongSession
    @ObservedObject var chords: ChordPlayer
    @ObservedObject var splitter: SplitterSession
    @State private var keyEntry = ""
    @State private var showModels = false
    @State private var playNote: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                referenceCard
                keyCard
                createRow
                if let blueprint = session.blueprint {
                    blueprintCard(blueprint)
                }
            }
            .padding(.trailing, 4)
        }
    }

    // MARK: Reference song

    private var referenceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Pick a song you like the feel of")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Spacer()
                    Text("Style reference only — your song is original")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.faint)
                }
                HStack(spacing: 8) {
                    StudioTextField(
                        placeholder: "Song and artist, for example: Dreams Fleetwood Mac",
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
                HStack(spacing: 8) {
                    Text("About")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.dim)
                        .frame(width: 42, alignment: .leading)
                    StudioTextField(
                        placeholder: "What should your song be about? (optional)",
                        text: $session.theme
                    )
                }
            }
        }
    }

    // MARK: Key

    private var keyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                if session.hasKey {
                    HStack(spacing: 12) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(Theme.good)
                                .frame(width: 8, height: 8)
                                .shadow(color: Theme.good.opacity(0.65), radius: 4)
                            Text("OpenRouter connected")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Theme.ink)
                        }
                        Rectangle()
                            .fill(Theme.stroke)
                            .frame(width: 1, height: 18)
                        HStack(spacing: 8) {
                            Text("Model")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Theme.dim)
                            modelPickerButton
                        }
                        Spacer(minLength: 8)
                        Button("Remove key") { self.session.removeKey() }
                    }
                } else {
                    Text("Your OpenRouter account")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Theme.ink)
                    HStack(spacing: 10) {
                        Button(action: {
                            self.session.signInWithOpenRouter { url in NSWorkspace.shared.open(url) }
                        }) {
                            HStack(spacing: 6) {
                                Image(systemName: "person.crop.circle.badge.checkmark")
                                Text("Sign in with OpenRouter").font(.system(size: 13, weight: .semibold))
                            }
                        }
                        .disabled(session.isWorking)
                        Text("Opens openrouter.ai in your browser. Your key is stored only in your Mac's Keychain.")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Text("or")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.faint)
                        StudioSecureField(placeholder: "paste a key you already have", text: $keyEntry, onCommit: { self.saveKey() })
                        Button("Save key") { self.saveKey() }
                            .disabled(keyEntry.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    HStack(spacing: 8) {
                        Text("Model")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Theme.dim)
                        modelPickerButton
                        Text("\"openrouter/free\" picks a free model for you.")
                            .font(.system(size: 11.5))
                            .foregroundColor(Theme.faint)
                    }
                }
            }
        }
    }

    private var modelPickerButton: some View {
        Button(action: {
            self.session.loadModels()
            self.showModels = true
        }) {
            HStack(spacing: 8) {
                Text(session.model)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(Theme.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Theme.accentGold.opacity(0.85))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minWidth: 210, maxWidth: 260, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .fill(Theme.surfaceWell)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .stroke(Theme.strokeStrong, lineWidth: 1)
            )
        }
        .buttonStyle(PlainButtonStyle())
        .popover(isPresented: $showModels, arrowEdge: .bottom) {
            ModelPicker(session: self.session, isPresented: self.$showModels)
        }
    }

    private func saveKey() {
        session.saveKey(keyEntry)
        keyEntry = ""
    }

    // MARK: Create

    private var createRow: some View {
        HStack(spacing: 10) {
            Button(action: {
                self.session.createBlueprint()
            }) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                    Text("Create my song idea").font(.system(size: 13.5, weight: .bold))
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(session.isWorking || session.reference == nil || !session.hasKey)
            if session.isWorking {
                ProgressView().controlSize(.small)
                Button("Cancel") { self.session.cancel() }
            }
            statusText
            Spacer()
        }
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
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .center, spacing: 10) {
                    Text(blueprint.title)
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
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
                        .foregroundColor(Theme.ink.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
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

                if !blueprint.chords.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(blueprint.chords.enumerated()), id: \.offset) { index, chord in
                                let playing = (self.chords.playingIndex == index)
                                VStack(spacing: 3) {
                                    Text(chord.symbol)
                                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                                        .foregroundColor(playing ? Theme.inkOnAccent : Theme.ink)
                                    Text(self.beatsText(chord.beats))
                                        .font(.system(size: 10.5))
                                        .foregroundColor(playing ? Theme.inkOnAccent.opacity(0.75) : Theme.dim)
                                }
                                .frame(minWidth: 62)
                                .padding(.vertical, 7)
                                .padding(.horizontal, 8)
                                .background(
                                    Group {
                                        if playing {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.warmBarGradient)
                                        } else {
                                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surfaceWell)
                                        }
                                    }
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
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

                if !blueprint.musicPrompt.isEmpty {
                    StudioDivider()
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("BACKING-TRACK DESCRIPTION")
                                .font(.system(size: 10, weight: .bold))
                                .tracking(1.1)
                                .foregroundColor(Theme.faint)
                            Text(blueprint.musicPrompt)
                                .font(.system(size: 12.5))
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

                StudioDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Make the music")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(Theme.ink)
                    HStack(spacing: 10) {
                        Button(action: { self.session.generateMusic(.song, thenSplit: true) }) {
                            VStack(spacing: 1) {
                                HStack(spacing: 5) {
                                    Image(systemName: "wand.and.stars")
                                    Text("Make my karaoke song").font(.system(size: 13, weight: .bold))
                                }
                                Text("full song with AI vocals, then split · about $0.08")
                                    .font(.system(size: 10))
                                    .foregroundColor(Theme.inkOnAccent.opacity(0.78))
                            }
                            .padding(.vertical, 2)
                            .padding(.horizontal, 4)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(session.isWorking || splitter.isWorking || !session.hasKey || !splitter.isConfigured)
                        .help(splitter.isConfigured
                              ? "Generates the song, then splits it so the guide vocal can be turned down or off"
                              : "Set up the splitter on the Mix tab first")
                        self.splitStatus
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach(MusicGenerator.Kind.allCases, id: \.self) { kind in
                            Button(action: { self.session.generateMusic(kind) }) {
                                VStack(spacing: 1) {
                                    Text(kind.title).font(.system(size: 12, weight: .semibold))
                                    Text(kind.priceHint).font(.system(size: 10)).foregroundColor(Theme.dim)
                                }
                                .padding(.vertical, 2)
                            }
                            .disabled(self.session.isWorking || !self.session.hasKey)
                        }
                        Spacer()
                    }
                    Text("Paid OpenRouter music models save straight to this song's folder and load onto the Mix tab. Lyrics are ready on the Sing tab.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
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
