import StudioBridgeCore
import SwiftUI

// Every view here sticks to SwiftUI as it shipped in macOS 11 (no materials, foregroundStyle,
// task, Table, Canvas and so on), so the same code runs on Big Sur.

struct ConsoleView: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var midi: MIDIManager
    let hub: AudioHub
    let session: SongSession
    let prompter: Teleprompter
    let chords: ChordPlayer
    let splitter: SplitterSession
    let recording: RecordingSession
    let coach: CoachSession
    private let learnPiano: Bool
    @State private var tab: ConsoleTab

    enum ConsoleTab: Hashable {
        case song, learn, lyrics, record, deck, hardware
    }

    init(bridge: BridgeController, hub: AudioHub, session: SongSession, prompter: Teleprompter, chords: ChordPlayer,
         splitter: SplitterSession, recording: RecordingSession, coach: CoachSession, initialTab: ConsoleTab = .song, learnPiano: Bool = false) {
        _tab = State(initialValue: initialTab)
        self.bridge = bridge
        self.midi = bridge.midi
        self.hub = hub
        self.session = session
        self.prompter = prompter
        self.chords = chords
        self.splitter = splitter
        self.recording = recording
        self.coach = coach
        self.learnPiano = learnPiano
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.system(size: 24))
                        .foregroundColor(Theme.accent)
                    Text("StudioBridge")
                        .font(.system(size: 19, weight: .heavy, design: .rounded))
                }
                TabBar(selection: $tab)
                Spacer()
                StatusChip(label: "Piano", connected: midi.pianoName != nil,
                           hint: "Yamaha P-125: connect USB TO HOST and switch it on.")
                StatusChip(label: "Pads", connected: midi.padsName != nil,
                           hint: "Maschine Mikro MK3: connect by USB, in MIDI mode.")
            }

            if let error = midi.startupError {
                Text(error)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content
                .frame(maxHeight: .infinity, alignment: .top)

            // The keyboard guide matters while playing; the writing tabs need the room instead.
            if tab == .deck || tab == .hardware {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Keyboard").font(.headline)
                            Text("dots mark the notes of " + bridge.config.key.title)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        PianoStripView(
                            held: bridge.heldKeys,
                            key: bridge.config.key,
                            splitNote: bridge.config.split.enabled ? bridge.config.split.splitNote : nil
                        )
                        .frame(height: 56)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
        .padding(.top, 6)                       // the title bar area above is part of the backdrop
        .frame(minWidth: 900, minHeight: 660)
        .background(Theme.background.edgesIgnoringSafeArea(.all))
        .buttonStyle(SoftButtonStyle())
        .accentColor(Theme.accent)
        .foregroundColor(.white)
    }

    private var content: some View {
        Group {
            if tab == .song {
                SongView(session: session, chords: chords, splitter: splitter)
            } else if tab == .lyrics {
                LyricsView(session: session, prompter: prompter, hub: hub, chords: chords, splitter: splitter)
            } else if tab == .learn {
                LearnView(coach: coach, recording: recording, hub: hub, bridge: bridge, session: session,
                          initial: learnPiano ? .piano : .drums)
            } else if tab == .record {
                RecordView(recording: recording, hub: hub, bridge: bridge, session: session, prompter: prompter)
            } else if tab == .deck {
                DeckView(hub: hub, splitter: splitter)
            } else {
                hardware
            }
        }
    }

    private var hardware: some View {
        HStack(alignment: .top, spacing: 12) {
            Card {
                PadDeckView(bridge: bridge)
            }
            .frame(width: 400)

            VStack(spacing: 12) {
                Card {
                    KeyboardSettingsView(bridge: bridge)
                }
                Card {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Ports for Ableton Live").font(.headline)
                        PortRow(name: midi.config.keysPortName, use: "turn on Track")
                        PortRow(name: midi.config.controlPortName, use: "turn on Remote")
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MIDI monitor").font(.headline)
                        MonitorList(events: midi.events)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }
}

struct Card<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .fill(Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .stroke(Theme.stroke, lineWidth: 1)
            )
    }
}

/// The four screens, as pills with icons.
private struct TabBar: View {
    @Binding var selection: ConsoleView.ConsoleTab

    private static let tabs: [(ConsoleView.ConsoleTab, String, String)] = [
        (.song, "Create", "sparkles"),
        (.learn, "Learn", "graduationcap.fill"),
        (.lyrics, "Sing", "music.mic"),
        (.record, "Record", "record.circle"),
        (.deck, "Mix", "slider.horizontal.3"),
        (.hardware, "Hardware", "pianokeys"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TabBar.tabs, id: \.0) { tab, title, symbol in
                Button(action: { self.selection = tab }) {
                    HStack(spacing: 6) {
                        Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                        Text(title).font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(self.selection == tab ? .white : Theme.dim)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Group {
                            if self.selection == tab {
                                Capsule().fill(Theme.accentGradient)
                            } else {
                                Capsule().fill(Color.clear)
                            }
                        }
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(4)
        .background(Capsule().fill(Theme.surface))
        .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
    }
}

private struct StatusChip: View {
    let label: String
    let connected: Bool
    let hint: String

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connected ? Theme.good : Theme.faint)
                .frame(width: 8, height: 8)
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundColor(connected ? .white : Theme.dim)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.surface))
        .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
        .help(connected ? "\(label): connected" : hint)
    }
}

private struct PortRow: View {
    let name: String
    let use: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.right.circle.fill").foregroundColor(.accentColor)
            Text(name).font(.system(size: 12, design: .monospaced))
            Text(use).font(.caption).foregroundColor(.secondary)
        }
    }
}

/// Split point, octave shifts and the song's key.
private struct KeyboardSettingsView: View {
    @ObservedObject var bridge: BridgeController

    var body: some View {
        let split = bridge.config.split
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: binding(\.enabled)) {
                Text("Split the keyboard").font(.headline)
            }
            Stepper(value: binding(\.splitNote), in: 36...84) {
                Text("Split at \(MIDINote.name(split.splitNote))")
            }
            .disabled(!split.enabled)
            HStack(spacing: 16) {
                Stepper(value: binding(\.lowerOctave), in: -2...2) {
                    Text("Left hand \(octaveText(split.lowerOctave))  (ch \(split.lowerChannel))")
                }
                Stepper(value: binding(\.upperOctave), in: -2...2) {
                    Text("Right hand \(octaveText(split.upperOctave))  (ch \(split.upperChannel))")
                }
            }
            .disabled(!split.enabled)
            HStack(spacing: 8) {
                Text("Song key")
                Picker("", selection: Binding(
                    get: { self.bridge.config.key.root },
                    set: { self.bridge.setKey(MusicalKey(root: $0, scale: self.bridge.config.key.scale)) }
                )) {
                    ForEach(0..<12, id: \.self) { index in
                        Text(MusicalKey.rootNames[index]).tag(index)
                    }
                }
                .labelsHidden()
                .frame(width: 64)
                Picker("", selection: Binding(
                    get: { self.bridge.config.key.scale },
                    set: { self.bridge.setKey(MusicalKey(root: self.bridge.config.key.root, scale: $0)) }
                )) {
                    ForEach(ScaleKind.allCases, id: \.self) { scale in
                        Text(scale.title).tag(scale)
                    }
                }
                .labelsHidden()
                .frame(width: 160)
            }
        }
    }

    private func octaveText(_ octave: Int) -> String {
        if octave == 0 { return "octave 0" }
        return "octave " + (octave > 0 ? "+\(octave)" : "\(octave)")
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<SplitSettings, Value>) -> Binding<Value> {
        return Binding(
            get: { self.bridge.config.split[keyPath: keyPath] },
            set: { newValue in
                var split = self.bridge.config.split
                split[keyPath: keyPath] = newValue
                self.bridge.setSplit(split)
            }
        )
    }
}

private struct MonitorList: View {
    let events: [MIDIMonitorEvent]

    var body: some View {
        if events.isEmpty {
            Text("Play a key or hit a pad. Messages show up here.")
                .font(.caption)
                .foregroundColor(.secondary)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(events) { event in
                            HStack(spacing: 8) {
                                Text(event.role == .piano ? "KEYS" : "PADS")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundColor(event.role == .piano ? .blue : .orange)
                                    .frame(width: 36, alignment: .leading)
                                Text(event.text)
                                    .font(.system(size: 11, design: .monospaced))
                            }
                            .id(event.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: events.last?.id) { last in
                    if let last = last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
        }
    }
}
