import AppKit
import StudioBridgeCore
import SwiftUI

// Every view here sticks to SwiftUI as it shipped in macOS 11 (no materials, foregroundStyle,
// task, Table, Canvas and so on), so the same code runs on Big Sur.

struct ConsoleView: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var midi: MIDIManager
    @ObservedObject var session: SongSession
    @ObservedObject var splitter: SplitterSession
    @ObservedObject private var themeMood = ThemeMoodStore.shared
    let hub: AudioHub
    let prompter: Teleprompter
    let chords: ChordPlayer
    let recording: RecordingSession
    let coach: CoachSession
    let stemLibrary: StemLibrarySession
    let voiceToStem: VoiceToStemSession
    private let learnPiano: Bool
    @State private var tab: ConsoleTab
    private enum ConsoleSheet: Identifiable {
        case settings, songManager
        var id: Int { self == .settings ? 0 : 1 }
    }
    @State private var activeSheet: ConsoleSheet?
    @AppStorage("console.showFlowGuide") private var showFlowGuide = true

    enum ConsoleTab: Hashable {
        case song, learn, lyrics, record, deck, hardware
    }

    init(bridge: BridgeController, hub: AudioHub, session: SongSession, prompter: Teleprompter, chords: ChordPlayer,
         splitter: SplitterSession, recording: RecordingSession, coach: CoachSession,
         stemLibrary: StemLibrarySession = StemLibrarySession(),
         voiceToStem: VoiceToStemSession = VoiceToStemSession(),
         initialTab: ConsoleTab = .song, learnPiano: Bool = false) {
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
        self.stemLibrary = stemLibrary
        self.voiceToStem = voiceToStem
        self.learnPiano = learnPiano
    }

    private var needsSetup: Bool {
        return !session.hasKey || !splitter.isConfigured
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                BrandLockup()
                    .fixedSize(horizontal: true, vertical: false)
                TabBar(selection: $tab)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    SongSwitcher(
                        session: session,
                        onNewSong: { self.tab = .song },
                        onManageSongs: { self.activeSheet = .songManager }
                    )
                    StatusChip(label: "Piano", connected: midi.pianoName != nil,
                               hint: "Yamaha P-125: connect USB TO HOST and switch it on.")
                        .fixedSize(horizontal: true, vertical: false)
                    StatusChip(label: "Pads", connected: midi.padsName != nil,
                               hint: "Maschine Mikro MK3: connect by USB, in MIDI mode.")
                        .fixedSize(horizontal: true, vertical: false)
                    GuitarStatusChip(hub: hub)
                        .fixedSize(horizontal: true, vertical: false)
                    if !showFlowGuide {
                        Button(action: { self.showFlowGuide = true }) {
                            Image(systemName: "signpost.right.fill")
                                .font(.system(size: 12))
                                .foregroundColor(Theme.accentGold)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Theme.surfaceWell))
                                .overlay(Circle().stroke(Theme.stroke, lineWidth: 1))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .help("Show the optional step-by-step song guide")
                    }
                    if !themeMood.rainAudioMuted && themeMood.rainIntensity != .off {
                        Button(action: { self.themeMood.rainAudioMuted = true }) {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.system(size: 11))
                                .foregroundColor(themeMood.neonAccent)
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(themeMood.surfaceWell))
                                .overlay(Circle().stroke(themeMood.neonAccent.opacity(0.55), lineWidth: 1))
                        }
                        .buttonStyle(PlainButtonStyle())
                        .help("Mute ambient rain sound")
                    }
                    MoodDialButton()
                        .fixedSize(horizontal: true, vertical: false)
                    Button(action: { self.activeSheet = .settings }) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 13))
                                .foregroundColor(Theme.dim)
                                .frame(width: 28, height: 26)
                                .background(Circle().fill(Theme.surfaceWell))
                                .overlay(Circle().stroke(Theme.stroke, lineWidth: 1))
                            if needsSetup {
                                Circle()
                                    .fill(Theme.warn)
                                    .frame(width: 7, height: 7)
                                    .offset(x: 1, y: -1)
                            }
                        }
                    }
                    .buttonStyle(PlainButtonStyle())
                    .help("Studio Settings: OpenRouter account, Yamaha mixer audio routing, splitter & Ableton ports")
                }
            }

            if tab != .hardware && showFlowGuide {
                SongFlowStrip(
                    tab: $tab,
                    session: session,
                    hub: hub,
                    prompter: prompter,
                    recording: recording,
                    onHide: { self.showFlowGuide = false }
                )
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
                            Text("Yamaha P-125 Keyboard")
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
                        .frame(height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color.black.opacity(0.5), lineWidth: 1)
                        )
                    }
                }
            }

            AppFooter()
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
        .padding(.top, 8)
        .frame(minWidth: 900, minHeight: 660)
        .background(Theme.background.edgesIgnoringSafeArea(.all))
        .buttonStyle(SoftButtonStyle())
        .accentColor(Theme.accent)
        .foregroundColor(Theme.ink)
        .sheet(item: $activeSheet) { sheet in
            if sheet == .settings {
                StudioSettingsSheet(
                    bridge: self.bridge,
                    midi: self.midi,
                    hub: self.hub,
                    session: self.session,
                    splitter: self.splitter,
                    stemLibrary: self.stemLibrary,
                    isPresented: Binding(get: { self.activeSheet == .settings }, set: { if !$0 { self.activeSheet = nil } })
                )
            } else {
                SongManagerSheet(
                    session: self.session,
                    hub: self.hub,
                    stemLibrary: self.stemLibrary,
                    isPresented: Binding(get: { self.activeSheet == .songManager }, set: { if !$0 { self.activeSheet = nil } })
                )
            }
        }
    }

    private var content: some View {
        Group {
            if tab == .song {
                SongView(
                    session: session,
                    chords: chords,
                    splitter: splitter,
                    bridge: bridge,
                    hub: hub,
                    onOpenSettings: { self.activeSheet = .settings }
                )
            } else if tab == .lyrics {
                LyricsView(session: session, prompter: prompter, hub: hub, chords: chords, splitter: splitter, songKey: bridge.config.key)
            } else if tab == .learn {
                LearnView(coach: coach, recording: recording, hub: hub, bridge: bridge, session: session,
                          initial: learnPiano ? .piano : .drums)
            } else if tab == .record {
                RecordView(recording: recording, hub: hub, bridge: bridge, session: session, prompter: prompter)
            } else if tab == .deck {
                DeckView(
                    hub: hub,
                    splitter: splitter,
                    stemLibrary: stemLibrary,
                    voiceToStem: voiceToStem,
                    projectFolder: session.projectFolder,
                    songName: session.blueprint?.title ?? session.projectFolder?.lastPathComponent ?? "",
                    songKey: bridge.config.key,
                    onOpenSettings: { self.activeSheet = .settings }
                )
            } else {
                hardware
            }
        }
    }

    private var hardware: some View {
        HStack(alignment: .top, spacing: 12) {
            Card {
                PadDeckView(bridge: bridge, hub: hub, session: session, recording: recording)
            }
            .frame(width: 420)

            VStack(spacing: 12) {
                Card {
                    KeyboardSettingsView(bridge: bridge)
                }
                Card {
                    RigOverviewCard(midi: midi, hub: hub, onOpenSettings: { self.activeSheet = .settings })
                }
            }
        }
    }
}

private struct GuitarStatusChip: View {
    @ObservedObject var hub: AudioHub

    var body: some View {
        StatusChip(label: "Guitar", connected: hub.mixerConnected,
                   hint: "Acoustic Guitar (Transducer): Yamaha MG10XU Port 3.")
    }
}

private struct RigOverviewCard: View {
    @ObservedObject var midi: MIDIManager
    @ObservedObject var hub: AudioHub
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("STUDIO RIG OVERVIEW")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.1)
                    .foregroundColor(Theme.accentGold)
                Spacer()
                Button(action: onOpenSettings) {
                    HStack(spacing: 5) {
                        Image(systemName: "gearshape")
                        Text("Ports & MIDI monitor")
                    }
                }
            }
            rigRow(icon: "pianokeys", title: "Yamaha P-125",
                   detail: midi.pianoName ?? "Connect USB TO HOST to play & light keys",
                   connected: midi.pianoName != nil)
            rigRow(icon: "square.grid.2x2.fill", title: "Maschine Mikro MK3",
                   detail: midi.padsName ?? "Switch to MIDI mode (Shift + Project) to drive scenes & drums",
                   connected: midi.padsName != nil)
            rigRow(icon: "guitars.fill", title: "Acoustic Guitar (Transducer)",
                   detail: hub.mixerConnected
                       ? "Yamaha MG10XU Port 3 · Live pickup into mixer"
                       : "Plug into Yamaha MG10XU Port 3 (center ¼\" jack)",
                   connected: hub.mixerConnected)
            rigRow(icon: "slider.vertical.3", title: "Yamaha MG10XU Mixer",
                   detail: "Ch 1–2 Mics · Ch 3 Acoustic Guitar · Output: \(hub.resolvedOutputName)",
                   connected: hub.mixerConnected)
            StudioDivider()
            HStack(spacing: 8) {
                StudioCheckbox(
                    title: "Live guitar tuner",
                    isOn: Binding(get: { self.hub.meterOn }, set: { self.hub.setMeter(on: $0) })
                )
                Spacer(minLength: 4)
                StudioDropdown(
                    selection: Binding(get: { self.hub.guitarTone }, set: { self.hub.setGuitarTone($0) }),
                    options: GuitarTonePreset.allCases.map { StudioDropdown.Option(value: $0, label: $0.title) }
                )
                .frame(width: 128)
                StudioCheckbox(
                    title: "Live Amp",
                    isOn: Binding(get: { self.hub.guitarMonitorOn }, set: { self.hub.setGuitarMonitor(on: $0) })
                )
                .help("Transform Port 3 acoustic guitar inline into an electric guitar amp sound (use headphones)")
            }
            if hub.meterOn {
                GuitarTunerStrip(levels: hub.levels, active: hub.meterOn)
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surfaceWell))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .topLeading)
    }

    private func rigRow(icon: String, title: String, detail: String, connected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundColor(connected ? Theme.accentGold : Theme.faint)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.surfaceWell))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.ink)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.dim)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }
}

struct Card<Content: View>: View {
    let content: Content
    @ObservedObject private var mood = ThemeMoodStore.shared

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

/// Left-to-right song progression tabs (1 Create → 2 Stems → 3 Practice → 4 Sing → 5 Record) + Rig utility.
private struct TabBar: View {
    @Binding var selection: ConsoleView.ConsoleTab
    @ObservedObject private var mood = ThemeMoodStore.shared

    private static let workflowTabs: [(ConsoleView.ConsoleTab, String, String)] = [
        (.song, "1 Create", "sparkles"),
        (.deck, "2 Stems", "slider.horizontal.3"),
        (.learn, "3 Practice", "graduationcap.fill"),
        (.lyrics, "4 Sing", "music.mic"),
        (.record, "5 Record", "record.circle"),
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TabBar.workflowTabs, id: \.0) { tab, title, symbol in
                self.tabButton(tab: tab, title: title, symbol: symbol)
            }
            Rectangle()
                .fill(Theme.strokeStrong)
                .frame(width: 1, height: 16)
                .padding(.horizontal, 3)
            self.tabButton(tab: .hardware, title: "Rig", symbol: "pianokeys")
        }
        .padding(4)
        .background(Capsule().fill(Theme.surfaceWell))
        .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
    }

    private func tabButton(tab: ConsoleView.ConsoleTab, title: String, symbol: String) -> some View {
        let active = (self.selection == tab)
        return Button(action: { self.selection = tab }) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: active ? .bold : .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(active ? Theme.inkOnAccent : Theme.dim)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 5.5)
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

/// Slim left-to-right progress bar & "Next step →" guide so the artist can move smoothly from
/// raw idea to finished exported song.
private struct SongFlowStrip: View {
    @Binding var tab: ConsoleView.ConsoleTab
    @ObservedObject var session: SongSession
    @ObservedObject var hub: AudioHub
    @ObservedObject var prompter: Teleprompter
    @ObservedObject var recording: RecordingSession
    let onHide: () -> Void

    private var hasSong: Bool { session.projectFolder != nil }
    private var hasStems: Bool { hub.duration > 0 || hub.files.contains(where: { $0 != nil }) }
    private var hasLyricsSynced: Bool { prompter.hasTimings }
    private var hasTakes: Bool { recording.recording.parts.contains(where: { $0.hasAudio }) }

    private var hintText: String {
        switch tab {
        case .song:
            return hasSong ? "Song idea ready — move right to build or split your stems." : "Start with a song idea, chords, and lyrics."
        case .deck:
            return hasStems ? "Stems loaded — swap tracks, beatbox/hum a stem, or move right to practice." : "Split your song, import/browse stems, or make one with Voice to Stem."
        case .learn:
            return "Practice the drum groove on pads and chords on your Yamaha P-125."
        case .lyrics:
            return hasLyricsSynced ? "Lyrics synced — rehearse your vocal delivery, then move right to record." : "Click Time automatically or Tap them in so lyrics glide smoothly with the music."
        case .record:
            return hasTakes ? "Takes captured — pick your best takes and export the finished song below." : "Arm Vocal or + Guitar (Port 3) and press Record to capture your performance."
        case .hardware:
            return ""
        }
    }

    private var nextStep: (tab: ConsoleView.ConsoleTab, label: String)? {
        switch tab {
        case .song: return (.deck, "Next: 2 Stems")
        case .deck: return (.learn, "Next: 3 Practice")
        case .learn: return (.lyrics, "Next: 4 Sing")
        case .lyrics: return (.record, "Next: 5 Record & Export")
        case .record, .hardware: return nil
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                stepDot(label: "Idea", done: hasSong, target: .song)
                stepDot(label: "Stems", done: hasStems, target: .deck)
                stepDot(label: "Synced", done: hasLyricsSynced, target: .lyrics)
                stepDot(label: "Recorded", done: hasTakes, target: .record)
            }
            Rectangle()
                .fill(Theme.strokeStrong)
                .frame(width: 1, height: 14)
            Text(hintText)
                .font(.system(size: 11.5))
                .foregroundColor(Theme.dim)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let next = nextStep {
                Button(action: { self.tab = next.tab }) {
                    HStack(spacing: 5) {
                        Text(next.label)
                            .font(.system(size: 11.5, weight: .bold))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 10.5, weight: .bold))
                    }
                    .foregroundColor(Theme.inkOnAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Theme.accentGradient))
                }
                .buttonStyle(PlainButtonStyle())
            }
            Button(action: onHide) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Theme.faint)
                    .padding(4)
            }
            .buttonStyle(PlainButtonStyle())
            .help("Hide step guide (you can jump to any tab freely at any time)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }

    private func stepDot(label: String, done: Bool, target: ConsoleView.ConsoleTab) -> some View {
        Button(action: { self.tab = target }) {
            HStack(spacing: 4) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 10.5))
                    .foregroundColor(done ? Theme.good : Theme.faint)
                Text(label)
                    .font(.system(size: 11, weight: done ? .semibold : .medium))
                    .foregroundColor(done ? Theme.ink : Theme.faint)
            }
        }
        .buttonStyle(PlainButtonStyle())
    }
}

private struct StatusChip: View {
    let label: String
    let connected: Bool
    let hint: String

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connected ? Theme.good : Theme.faint.opacity(0.6))
                .frame(width: 7, height: 7)
                .shadow(color: connected ? Theme.good.opacity(0.75) : .clear, radius: 4)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(connected ? Theme.ink : Theme.dim)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.surfaceWell))
        .overlay(Capsule().stroke(connected ? Theme.good.opacity(0.35) : Theme.stroke, lineWidth: 1))
        .help(connected ? "\(label): connected" : hint)
    }
}

/// Standard Bamcio ownership and version footer.
private struct AppFooter: View {
    private static let version: String = {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String) ?? "0.1.0"
    }()

    private static let commit: String = {
        let info = Bundle.main.infoDictionary
        return (info?["StudioBridgeCommit"] as? String) ?? "dev"
    }()

    var body: some View {
        VStack(spacing: 5) {
            StudioDivider()
            VStack(spacing: 2) {
                Text("© 2026 StudioBridge AI · Bamcio Ventures LLC")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.dim)
                Text("v\(AppFooter.version) · local · build \(AppFooter.commit)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Theme.faint)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
        }
    }
}

/// Compact header song switcher: jump between saved songs or open the Songs folder.
private struct SongSwitcher: View {
    @ObservedObject var session: SongSession
    let onNewSong: () -> Void
    let onManageSongs: () -> Void

    private var currentTitle: String {
        if let title = session.blueprint?.title, !title.isEmpty { return title }
        if let folder = session.projectFolder { return folder.lastPathComponent }
        return "Songs"
    }

    var body: some View {
        let projects = session.savedProjects()
        return Menu {
            if projects.isEmpty {
                Text("No saved songs yet")
            } else {
                ForEach(projects, id: \.self) { folder in
                    let isCurrent = (self.session.projectFolder?.standardizedFileURL == folder.standardizedFileURL)
                    Button(action: { self.session.openProject(at: folder) }) {
                        Text(isCurrent ? "✓  \(folder.lastPathComponent)" : folder.lastPathComponent)
                    }
                }
            }
            Divider()
            Button("Start a new song…") { self.onNewSong() }
            Button("Backup & Clean Up Songs…") { self.onManageSongs() }
            Button("Show Songs folder in Finder") {
                NSWorkspace.shared.open(self.session.projectsRoot)
            }
        } label: {
            Text(currentTitle)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(Theme.accentGold)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .menuStyle(BorderlessButtonMenuStyle())
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .frame(maxWidth: 118)
        .background(Capsule().fill(Theme.surfaceWell))
        .overlay(Capsule().stroke(Theme.accent.opacity(0.35), lineWidth: 1))
        .help("Switch between your saved songs")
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
