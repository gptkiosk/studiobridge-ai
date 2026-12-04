import AppKit
import StudioBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// Mix: transport, vocal mode, key shift, three-row stem deck, splitter, and metronome.
/// Audio device & splitter configuration live in Studio Settings so this screen stays focused on mixing.
struct DeckView: View {
    @ObservedObject var hub: AudioHub
    @ObservedObject var splitter: SplitterSession
    @ObservedObject var stemLibrary: StemLibrarySession
    @ObservedObject var voiceToStem: VoiceToStemSession
    var projectFolder: URL? = nil
    var songName: String = ""
    var songKey: MusicalKey = MusicalKey()
    var onOpenSettings: () -> Void = {}
    private enum DeckSheet: Identifiable {
        case stemBrowser, voiceToStem
        var id: Int { self == .stemBrowser ? 0 : 1 }
    }
    @State private var activeSheet: DeckSheet?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PracticeTransport(hub: hub, clock: hub.clock)

            Card {
                VStack(spacing: 11) {
                    ForEach(0..<AudioHub.audioSlots, id: \.self) { slot in
                        StemRow(hub: self.hub, stemLibrary: self.stemLibrary, projectFolder: self.projectFolder, slot: slot)
                    }
                    StudioDivider()
                    SplitRow(
                        hub: hub,
                        splitter: splitter,
                        onOpenSettings: onOpenSettings,
                        onOpenStems: { self.activeSheet = .stemBrowser },
                        onOpenVoiceToStem: { self.activeSheet = .voiceToStem }
                    )
                    StudioDivider()
                    MetronomeRow(hub: hub, onOpenSettings: onOpenSettings)
                }
            }

            if let message = hub.message {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Theme.warn)
                    Text(message).font(.system(size: 12.5)).foregroundColor(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Dismiss") { self.hub.message = nil }
                }
            }
            Spacer(minLength: 0)
        }
        .sheet(item: $activeSheet) { sheet in
            if sheet == .stemBrowser {
                StemBrowserSheet(
                    library: self.stemLibrary,
                    hub: self.hub,
                    projectFolder: self.projectFolder,
                    onOpenSettings: self.onOpenSettings,
                    isPresented: Binding(get: { self.activeSheet == .stemBrowser }, set: { if !$0 { self.activeSheet = nil } })
                )
            } else {
                VoiceToStemSheet(
                    voice: self.voiceToStem,
                    hub: self.hub,
                    songName: self.songName,
                    songKey: self.songKey,
                    isPresented: Binding(get: { self.activeSheet == .voiceToStem }, set: { if !$0 { self.activeSheet = nil } })
                )
            }
        }
    }
}

private struct StemRow: View {
    @ObservedObject var hub: AudioHub
    @ObservedObject var stemLibrary: StemLibrarySession
    let projectFolder: URL?
    let slot: Int
    @State private var isTargeted = false

    var body: some View {
        return VStack(spacing: 6) {
            mainRow
            if !hub.layers[slot].isEmpty { layerChips }
        }
    }

    private var mainRow: some View {
        let state = hub.stems[slot]
        return HStack(spacing: 10) {
            Text(StemKind(rawValue: slot)?.title ?? "")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.ink)
                .frame(width: 130, alignment: .leading)
            fileArea
            ToggleChip(label: "M", isOn: state.muted, color: Theme.recordRed, help: "Mute") {
                self.hub.setMuted(!state.muted, slot: self.slot)
            }
            ToggleChip(label: "S", isOn: state.solo, color: Theme.accentGold, help: "Solo") {
                self.hub.setSolo(!state.solo, slot: self.slot)
            }
            StudioSlider(
                value: Binding(get: { Double(state.volume) }, set: { self.hub.setVolume(Float($0), slot: self.slot) }),
                range: 0...1,
                trackHeight: 4.5,
                thumbSize: 13
            )
            .frame(width: 116)
            .help("Volume")
        }
        .frame(height: 38)
    }

    /// The row's separate instruments, when the song was split that finely.
    private var layerChips: some View {
        HStack(spacing: 6) {
            Text("").frame(width: 130)
            ForEach(hub.layers[slot]) { layer in
                Button(action: { self.hub.setLayerMuted(!layer.muted, slot: self.slot, layer: layer.id) }) {
                    HStack(spacing: 4) {
                        Image(systemName: layer.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 9))
                        Text(layer.name).font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(layer.muted ? Theme.faint : Theme.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(layer.muted ? Theme.surfaceWell : Theme.accent.opacity(0.24)))
                    .overlay(Capsule().stroke(layer.muted ? Theme.stroke : Theme.accent.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(PlainButtonStyle())
                .help(layer.muted ? "Click to switch \(layer.name) on (right-click to solo or remove)" : "Click to switch \(layer.name) off (right-click to solo or remove)")
                .contextMenu {
                    Button("Solo \(layer.name) in this row") {
                        self.hub.soloLayer(slot: self.slot, layer: layer.id)
                    }
                    Button(layer.muted ? "Switch on" : "Switch off") {
                        self.hub.setLayerMuted(!layer.muted, slot: self.slot, layer: layer.id)
                    }
                    Divider()
                    Button("Remove from row") {
                        self.hub.removeLayer(slot: self.slot, layer: layer.id)
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var fileArea: some View {
        HStack(spacing: 6) {
            if let url = hub.files[slot] {
                HStack(spacing: 5) {
                    Image(systemName: "waveform")
                        .foregroundColor(Theme.accentGold)
                    Text(url.lastPathComponent)
                        .foregroundColor(Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.accent.opacity(0.20)))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Theme.accent.opacity(0.38), lineWidth: 1))
                .onDrag { NSItemProvider(object: url as NSURL) }
                .help("Drag onto an Ableton Live track")
                Spacer(minLength: 0)
                Button(action: { self.hub.clear(slot: self.slot) }) {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(PlainButtonStyle())
                .foregroundColor(Theme.faint)
                .help("Remove this file")
            } else {
                Text("Drop an audio file here")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.faint)
                Spacer(minLength: 0)
                Button("Choose…") { self.chooseFile() }
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.surfaceWell)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isTargeted ? Theme.accentGold : Theme.stroke,
                        style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: hub.files[slot] == nil ? [4, 3] : []))
        )
        .onDrop(of: [UTType.fileURL], isTargeted: $isTargeted) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url = url else { return }
                DispatchQueue.main.async {
                    var isDir: ObjCBool = false
                    let existsDir = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
                    if existsDir || url.pathExtension.lowercased() == "zip" {
                        self.stemLibrary.importPack(from: url, into: self.projectFolder)
                    } else {
                        self.hub.load(url, into: self.slot)
                    }
                }
            }
            return true
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            hub.load(url, into: slot)
        }
    }
}

/// Sends the song in the Backing track row to the splitter and shows the result.
/// Refuses to re-split an already-split `Backing.wav` (which has no vocals); instead,
/// if the original unsplit song exists beside the parts folder, it re-splits that original file.
private struct SplitRow: View {
    @ObservedObject var hub: AudioHub
    @ObservedObject var splitter: SplitterSession
    let onOpenSettings: () -> Void
    let onOpenStems: () -> Void
    let onOpenVoiceToStem: () -> Void

    private var isAlreadySplit: Bool {
        guard let file = hub.files[0] else { return false }
        let isBackingName = file.lastPathComponent.lowercased() == "backing.wav"
        let inPartsFolder = file.deletingLastPathComponent().lastPathComponent.hasSuffix(" parts")
        let hasOtherStems = (hub.files[1] != nil || hub.files[2] != nil)
        return isBackingName && (inPartsFolder || hasOtherStems)
    }

    /// The file to send to the splitter: either the unsplit track in slot 0, or the original
    /// unsplit song beside `<name> parts/` when the deck already holds split stems.
    private var splitSource: URL? {
        guard let file = hub.files[0] else { return nil }
        guard isAlreadySplit else { return file }
        let folder = file.deletingLastPathComponent()
        let folderName = folder.lastPathComponent
        guard folderName.hasSuffix(" parts") else { return nil }
        let baseName = String(folderName.dropLast(" parts".count))
        let parent = folder.deletingLastPathComponent()
        for ext in ["mp3", "wav", "m4a", "aiff", "flac"] {
            let candidate = parent.appendingPathComponent(baseName + "." + ext)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private var buttonTitle: String {
        if !isAlreadySplit { return "Split song into parts" }
        return splitSource != nil ? "Re-split original song" : "Already split"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 12) {
                Button(action: {
                    if let source = self.splitSource { self.splitter.split(source) }
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: isAlreadySplit && splitSource == nil ? "checkmark.circle.fill" : "scissors")
                        Text(buttonTitle).font(.system(size: 12.5, weight: .bold))
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(splitSource == nil || splitter.isWorking || !splitter.isConfigured)
                .help(isAlreadySplit
                      ? (splitSource != nil
                         ? "Re-splits the original unsplit song file instead of the already-split Backing track"
                         : "This song is already split into Backing, Rhythm and Vocals. Drop a new full song into Backing track to split it.")
                      : "Splits the song in the Backing track row into backing, rhythm and vocals")

                StudioCheckbox(
                    title: "Each instrument too",
                    isOn: Binding(get: { self.splitter.everyInstrument }, set: { self.splitter.setEveryInstrument($0) })
                )
                .help("Adds separate drums, bass, guitar, piano and other files for editing in Ableton Live")

                if splitter.isWorking {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { self.splitter.cancel() }
                }
                statusText
                Spacer(minLength: 0)
                if !splitter.isConfigured {
                    Button("Set up splitter…") { self.onOpenSettings() }
                }
                Button(action: onOpenVoiceToStem) {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform.and.mic")
                            .foregroundColor(Theme.accentGold)
                        Text("Voice to Stem…")
                    }
                }
                .help("Beatbox a drum groove or hum a melody into your microphone and turn it into a stem")
                Button(action: onOpenStems) {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down.on.square")
                            .foregroundColor(Theme.accentGold)
                        Text("Import / Browse Stems…")
                    }
                }
                .help("Import a .zip or folder of stems, browse your Splice/Loopcloud/Maschine folder, or search Freesound.org")
            }

            if !splitter.parts.isEmpty {
                HStack(spacing: 6) {
                    Text("Instruments").font(.system(size: 11.5)).foregroundColor(Theme.dim)
                    ForEach(splitter.parts, id: \.self) { url in
                        HStack(spacing: 4) {
                            Image(systemName: "waveform").foregroundColor(Theme.accentGold)
                            Text(url.deletingPathExtension().lastPathComponent).foregroundColor(Theme.ink)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.accent.opacity(0.18)))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Theme.accent.opacity(0.35), lineWidth: 1))
                        .onDrag { NSItemProvider(object: url as NSURL) }
                        .help("Drag onto an Ableton Live track")
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var statusText: some View {
        switch splitter.status {
        case .idle: return StatusText(kind: .idle, text: "")
        case let .working(text): return StatusText(kind: .working, text: text)
        case let .failed(text): return StatusText(kind: .failed, text: text)
        case let .done(text): return StatusText(kind: .done, text: text)
        }
    }
}

private struct MetronomeRow: View {
    @ObservedObject var hub: AudioHub
    let onOpenSettings: () -> Void

    var body: some View {
        let slot = AudioHub.metronomeSlot
        let state = hub.stems[slot]
        return HStack(spacing: 14) {
            StudioCheckbox(
                title: "Metronome",
                isOn: Binding(get: { !state.muted }, set: { self.hub.setMuted(!$0, slot: slot) }),
                bold: true
            )
            .frame(width: 130, alignment: .leading)

            StudioStepper(
                value: Binding(get: { self.hub.bpm }, set: { self.hub.setBPM($0) }),
                range: 40...240,
                label: "\(hub.bpm) BPM"
            )

            StudioCheckbox(
                title: "One-bar count-in",
                isOn: Binding(get: { self.hub.countIn }, set: { self.hub.setCountIn($0) })
            )

            Spacer()

            Button(action: onOpenSettings) {
                HStack(spacing: 5) {
                    Image(systemName: "speaker.wave.2")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.accentGold)
                    Text(hub.resolvedOutputName)
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.dim)
                        .lineLimit(1)
                }
            }
            .help("Change audio output or mixer input in Studio Settings")

            StudioSlider(
                value: Binding(get: { Double(state.volume) }, set: { self.hub.setVolume(Float($0), slot: slot) }),
                range: 0...1,
                trackHeight: 4.5,
                thumbSize: 13
            )
            .frame(width: 116)
            .help("Click volume")
        }
        .frame(height: 32)
    }
}

struct MeterBar: View {
    let label: String
    let level: Float
    let clipping: Bool
    let active: Bool

    var body: some View {
        let decibels = DeckMath.decibels(level)
        return HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.dim)
                .frame(width: 62, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                        .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).stroke(Theme.stroke, lineWidth: 0.75))
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(
                            LinearGradient(
                                gradient: Gradient(colors: [Theme.good, Theme.warn, Theme.recordRed]),
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geometry.size.width * CGFloat(DeckMath.meterFraction(self.level)))
                }
            }
            .frame(height: 9)
            Text(active ? (decibels <= -60 ? "  -∞" : String(format: "%4.0f", decibels)) + " dB" : "off")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(Theme.faint)
                .frame(width: 56, alignment: .trailing)
            Text("CLIP")
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Theme.recordRed))
                .opacity(clipping ? 1 : 0.14)
        }
    }
}

private struct ToggleChip: View {
    let label: String
    let isOn: Bool
    let color: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .heavy))
                .foregroundColor(isOn ? Theme.inkOnAccent : Theme.dim)
                .frame(width: 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isOn ? color : Theme.surfaceWell)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(isOn ? color : Theme.strokeStrong, lineWidth: 1)
                )
        }
        .buttonStyle(PlainButtonStyle())
        .help(help)
    }
}
