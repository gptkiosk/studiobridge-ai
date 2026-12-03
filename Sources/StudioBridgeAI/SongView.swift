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
            VStack(alignment: .leading, spacing: 8) {
                Text("Pick a song you like the feel of").font(.headline)
                HStack {
                    TextField("Song and artist, for example: Dreams Fleetwood Mac", text: $session.query, onCommit: { self.session.search() })
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                    Button("Find") { self.session.search() }
                        .disabled(session.isWorking)
                }
                ForEach(session.matches) { match in
                    HStack(spacing: 8) {
                        Image(systemName: self.session.selected == match ? "largecircle.fill.circle" : "circle")
                            .foregroundColor(self.session.selected == match ? .accentColor : .secondary)
                        Text(match.title).font(.system(size: 13, weight: .semibold))
                        Text(match.summary).font(.caption).foregroundColor(.secondary)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { self.session.select(match) }
                }
                if !session.matches.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: session.selected == nil ? "largecircle.fill.circle" : "circle")
                            .foregroundColor(session.selected == nil ? .accentColor : .secondary)
                        Text("None of these: use exactly what I typed").font(.system(size: 13))
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { self.session.useTypedText() }
                }
                HStack {
                    Text("About").font(.caption).foregroundColor(.secondary)
                    TextField("What should your song be about? Optional, for example: driving home after a night shift", text: $session.theme)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                }
                Text("The song is only a style reference. What you get back is new: its own chords, words and title.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Key

    private var keyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Your OpenRouter account").font(.headline)
                if session.hasKey {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").foregroundColor(.green)
                        Text("A key is saved in your Mac's Keychain.")
                        Spacer()
                        Button("Remove key") { self.session.removeKey() }
                    }
                } else {
                    HStack(spacing: 10) {
                        Button(action: {
                            self.session.signInWithOpenRouter { url in NSWorkspace.shared.open(url) }
                        }) {
                            HStack(spacing: 5) {
                                Image(systemName: "person.crop.circle.badge.checkmark")
                                Text("Sign in with OpenRouter").font(.system(size: 13, weight: .semibold))
                            }
                        }
                        .disabled(session.isWorking)
                        Text("Opens openrouter.ai in your browser. You sign in there and approve a key for this app; your password never comes here.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Text("or").font(.caption).foregroundColor(.secondary)
                        SecureField("paste a key you already have", text: $keyEntry, onCommit: { self.saveKey() })
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                        Button("Save key") { self.saveKey() }
                            .disabled(keyEntry.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text("Either way the key is stored only in your Mac's Keychain.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                HStack(spacing: 8) {
                    Text("Model").font(.caption).foregroundColor(.secondary)
                    Button(action: {
                        self.session.loadModels()
                        self.showModels = true
                    }) {
                        HStack(spacing: 6) {
                            Text(session.model).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10))
                        }
                        .frame(minWidth: 220, alignment: .leading)
                    }
                    .popover(isPresented: $showModels, arrowEdge: .bottom) {
                        ModelPicker(session: self.session, isPresented: self.$showModels)
                    }
                    Text("\"openrouter/free\" picks a free model for you.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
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
                    Text("Create my song idea").font(.system(size: 14, weight: .bold))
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
            return Text("").foregroundColor(.secondary)
        case let .working(text):
            return Text(text).foregroundColor(.secondary)
        case let .failed(text):
            return Text(text).foregroundColor(.red)
        case let .done(text):
            return Text(text).foregroundColor(.green)
        }
    }

    // MARK: Blueprint

    private func blueprintCard(_ blueprint: VibeBlueprint) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(blueprint.title).font(.system(size: 18, weight: .bold))
                    Text("\(blueprint.bpm) BPM · \(blueprint.key.title)")
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                if !blueprint.groove.isEmpty {
                    Text(blueprint.groove).fixedSize(horizontal: false, vertical: true)
                }

                if let notes = blueprint.styleNotes, !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Style notes").font(.caption).foregroundColor(.secondary)
                        Text(notes).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !blueprint.chords.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(blueprint.chords.enumerated()), id: \.offset) { index, chord in
                                VStack(spacing: 2) {
                                    Text(chord.symbol).font(.system(size: 15, weight: .semibold))
                                    Text(self.beatsText(chord.beats)).font(.caption).foregroundColor(.secondary)
                                }
                                .frame(minWidth: 54)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(self.chords.playingIndex == index ? Color.accentColor.opacity(0.6) : Color.gray.opacity(0.2))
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
                                Text(url.lastPathComponent)
                            }
                            .font(.system(size: 12))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.22)))
                            .onDrag { NSItemProvider(object: url as NSURL) }
                            .help("Drag onto a MIDI track in Ableton Live")
                        }
                        if let note = playNote {
                            Text(note).font(.caption).foregroundColor(.orange)
                        }
                        Spacer()
                    }
                }

                if !blueprint.musicPrompt.isEmpty {
                    Divider()
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Backing-track description").font(.caption).foregroundColor(.secondary)
                            Text(blueprint.musicPrompt).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(blueprint.musicPrompt, forType: .string)
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Make the music").font(.headline)
                    HStack(spacing: 10) {
                        Button(action: { self.session.generateMusic(.song, thenSplit: true) }) {
                            VStack(spacing: 1) {
                                HStack(spacing: 5) {
                                    Image(systemName: "wand.and.stars")
                                    Text("Make my karaoke song").font(.system(size: 13, weight: .bold))
                                }
                                Text("full song with AI vocals, then split · about $0.08").font(.system(size: 10)).foregroundColor(Color.white.opacity(0.8))
                            }
                            .padding(.vertical, 3)
                            .padding(.horizontal, 4)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(session.isWorking || splitter.isWorking || !session.hasKey || !splitter.isConfigured)
                        .help(splitter.isConfigured
                              ? "Generates the song, then splits it so the guide vocal can be turned down or off"
                              : "Set up the splitter on the Karaoke tab first")
                        self.splitStatus
                        Spacer(minLength: 0)
                    }
                    Text("One step: the song is generated with a guide singer, then split into backing, rhythm and vocals and loaded on the Karaoke tab. Or make one piece at a time:")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        ForEach(MusicGenerator.Kind.allCases, id: \.self) { kind in
                            Button(action: { self.session.generateMusic(kind) }) {
                                VStack(spacing: 1) {
                                    Text(kind.title).font(.system(size: 12, weight: .semibold))
                                    Text(kind.priceHint).font(.system(size: 10)).foregroundColor(.secondary)
                                }
                                .padding(.vertical, 2)
                            }
                            .disabled(self.session.isWorking || !self.session.hasKey)
                        }
                        Spacer()
                    }
                    Text("These use OpenRouter's paid music models and are charged to your OpenRouter credit each time you press a button. The result is saved in the song's folder and loaded into the Backing track slot on the Karaoke tab.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("The words are on the Lyrics tab. Tempo and key have been set for the metronome and the keyboard guide.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Progress of the split that follows a generated song.
    private var splitStatus: some View {
        switch splitter.status {
        case .idle: return Text("")
        case let .working(text): return Text(text).font(.caption).foregroundColor(.secondary)
        case let .failed(text): return Text(text).font(.caption).foregroundColor(.red)
        case let .done(text): return Text(text).font(.caption).foregroundColor(.green)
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
            HStack {
                TextField("Filter by name, for example: gemma", text: $filter)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                Toggle("Free only", isOn: $freeOnly)
                Button(action: { self.session.loadModels(force: true) }) {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(session.modelsLoading)
                .help("Reload the list")
            }
            if session.modelsLoading {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Loading models…").foregroundColor(.secondary)
                }
            } else if let error = session.modelsError {
                Text(error).foregroundColor(.red).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("\(shown.count) of \(session.models.count) models")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { model in
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .opacity(model.id == self.session.model ? 1 : 0)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(model.name).font(.system(size: 13))
                                Text(model.id).font(.system(size: 10, design: .monospaced)).foregroundColor(.secondary)
                            }
                            Spacer()
                            if model.isFree {
                                Text("FREE")
                                    .font(.system(size: 9, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.green.opacity(0.3)))
                            }
                        }
                        .padding(.vertical, 5)
                        .padding(.horizontal, 6)
                        .background(model.id == self.session.model ? Color.accentColor.opacity(0.18) : Color.clear)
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
    }
}
