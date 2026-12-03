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
            HStack(spacing: 14) {
                BrandLockup()
                TabBar(selection: $tab)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    StatusChip(label: "Piano", connected: midi.pianoName != nil,
                               hint: "Yamaha P-125: connect USB TO HOST and switch it on.")
                    StatusChip(label: "Pads", connected: midi.padsName != nil,
                               hint: "Maschine Mikro MK3: connect by USB, in MIDI mode.")
                }
            }

            if let error = midi.startupError {
                Text(error)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Theme.recordRed)
                    .fixedSize(horizontal: false, vertical: true)
            }

            content
                .frame(maxHeight: .infinity, alignment: .top)

            // The keyboard guide matters while playing; the writing tabs need the room instead.
            if tab == .deck || tab == .hardware {
                Card {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("Keyboard")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(Theme.ink)
                            Text("dots mark the notes of " + bridge.config.key.title)
                                .font(.system(size: 11.5))
                                .foregroundColor(Theme.dim)
                            Spacer()
                        }
                        PianoStripView(
                            held: bridge.heldKeys,
                            key: bridge.config.key,
                            splitNote: bridge.config.split.enabled ? bridge.config.split.splitNote : nil
                        )
                        .frame(height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color.black.opacity(0.5), lineWidth: 1)
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
        .padding(.top, 8)
        .frame(minWidth: 900, minHeight: 660)
        .background(Theme.background.edgesIgnoringSafeArea(.all))
        .buttonStyle(SoftButtonStyle())
        .accentColor(Theme.accent)
        .foregroundColor(Theme.ink)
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
            .frame(width: 404)

            VStack(spacing: 12) {
                Card {
                    KeyboardSettingsView(bridge: bridge)
                }
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Ports for Ableton Live")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(Theme.ink)
                        PortRow(name: midi.config.keysPortName, use: "turn on Track")
                        PortRow(name: midi.config.controlPortName, use: "turn on Remote")
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MIDI monitor")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(Theme.ink)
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
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(Theme.surface)
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [Theme.topHighlight, Color.clear]),
                                startPoint: .top,
                                endPoint: UnitPoint(x: 0.5, y: 0.25)
                            )
                        )
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .stroke(Theme.stroke, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.22), radius: 6, x: 0, y: 2)
    }
}

/// The six screens, as tactile pills in a recessed studio bar.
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
        HStack(spacing: 3) {
            ForEach(TabBar.tabs, id: \.0) { tab, title, symbol in
                let active = (self.selection == tab)
                Button(action: { self.selection = tab }) {
                    HStack(spacing: 5) {
                        Image(systemName: symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(title)
                            .font(.system(size: 12.5, weight: active ? .bold : .semibold))
                    }
                    .foregroundColor(active ? Theme.inkOnAccent : Theme.dim)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6.5)
                    .background(
                        Group {
                            if active {
                                Capsule()
                                    .fill(Theme.accentGradient)
                                    .shadow(color: Theme.accent.opacity(0.32), radius: 6, x: 0, y: 1)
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
        .background(Capsule().fill(Theme.surfaceWell))
        .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
    }
}

private struct StatusChip: View {
    let label: String
    let connected: Bool
    let hint: String

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(connected ? Theme.good : Theme.faint.opacity(0.6))
                .frame(width: 7, height: 7)
                .shadow(color: connected ? Theme.good.opacity(0.75) : .clear, radius: 4)
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(connected ? Theme.ink : Theme.dim)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.surfaceWell))
        .overlay(Capsule().stroke(connected ? Theme.good.opacity(0.35) : Theme.stroke, lineWidth: 1))
        .help(connected ? "\(label): connected" : hint)
    }
}

private struct PortRow: View {
    let name: String
    let use: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "arrow.right.circle.fill")
                .font(.system(size: 12))
                .foregroundColor(Theme.accentGold)
            Text(name)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.ink)
            Text(use)
                .font(.system(size: 11.5))
                .foregroundColor(Theme.dim)
        }
    }
}

/// Split point, octave shifts and the song's key.
private struct KeyboardSettingsView: View {
    @ObservedObject var bridge: BridgeController

    private var rootOptions: [StudioDropdown<Int>.Option] {
        return (0..<12).map { StudioDropdown.Option(value: $0, label: MusicalKey.rootNames[$0]) }
    }

    private var scaleOptions: [StudioDropdown<ScaleKind>.Option] {
        return ScaleKind.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
    }

    var body: some View {
        let split = bridge.config.split
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                StudioCheckbox(title: "Split the keyboard", isOn: binding(\.enabled), bold: true)
                Spacer()
                StudioStepper(
                    value: Binding(
                        get: { Int(self.bridge.config.split.splitNote) },
                        set: { newValue in
                            var updated = self.bridge.config.split
                            updated.splitNote = UInt8(clamping: newValue)
                            self.bridge.setSplit(updated)
                        }
                    ),
                    range: 36...84,
                    label: "Split at \(MIDINote.name(split.splitNote))"
                )
                .disabled(!split.enabled)
            }
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text("Left hand")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.dim)
                    StudioStepper(
                        value: binding(\.lowerOctave),
                        range: -2...2,
                        label: "\(octaveText(split.lowerOctave)) · ch \(split.lowerChannel)"
                    )
                }
                HStack(spacing: 6) {
                    Text("Right hand")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.dim)
                    StudioStepper(
                        value: binding(\.upperOctave),
                        range: -2...2,
                        label: "\(octaveText(split.upperOctave)) · ch \(split.upperChannel)"
                    )
                }
            }
            .disabled(!split.enabled)
            HStack(spacing: 8) {
                Text("Song key")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(Theme.dim)
                StudioDropdown(
                    selection: Binding(
                        get: { self.bridge.config.key.root },
                        set: { self.bridge.setKey(MusicalKey(root: $0, scale: self.bridge.config.key.scale)) }
                    ),
                    options: rootOptions
                )
                .frame(width: 72)
                StudioDropdown(
                    selection: Binding(
                        get: { self.bridge.config.key.scale },
                        set: { self.bridge.setKey(MusicalKey(root: self.bridge.config.key.root, scale: $0)) }
                    ),
                    options: scaleOptions
                )
                .frame(width: 165)
                Spacer()
            }
        }
    }

    private func octaveText(_ octave: Int) -> String {
        if octave == 0 { return "0 oct" }
        return (octave > 0 ? "+\(octave)" : "\(octave)") + " oct"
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
                .font(.system(size: 12))
                .foregroundColor(Theme.faint)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(events) { event in
                            HStack(spacing: 8) {
                                Text(event.role == .piano ? "KEYS" : "PADS")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(event.role == .piano ? Theme.yamahaBlue : Theme.accentGold)
                                    .frame(width: 36, alignment: .leading)
                                Text(event.text)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Theme.ink)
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
