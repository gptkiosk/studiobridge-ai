import AppKit
import StudioBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// The karaoke deck: transport, vocal mode, key shift, the three audio slots, metronome, and mixer I/O.
struct DeckView: View {
    @ObservedObject var hub: AudioHub
    @ObservedObject var splitter: SplitterSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PracticeTransport(hub: hub, clock: hub.clock)

            Card {
                VStack(spacing: 9) {
                    ForEach(0..<AudioHub.audioSlots, id: \.self) { slot in
                        StemRow(hub: self.hub, slot: slot)
                    }
                    StudioDivider()
                    SplitRow(hub: hub, splitter: splitter)
                    StudioDivider()
                    MetronomeRow(hub: hub)
                }
            }

            Card {
                DevicesRow(hub: hub, levels: hub.levels)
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
    }
}

private struct StemRow: View {
    @ObservedObject var hub: AudioHub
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
            .frame(width: 110)
            .help("Volume")
        }
        .frame(height: 36)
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
                .help(layer.muted ? "Switch \(layer.name) back on" : "Switch \(layer.name) off")
            }
            Spacer(minLength: 0)
        }
    }

    private var fileArea: some View {
        HStack(spacing: 6) {
            if let url = hub.files[slot] {
                // Drag this badge onto an Ableton Live track or into the Finder.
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
                DispatchQueue.main.async { self.hub.load(url, into: self.slot) }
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
private struct SplitRow: View {
    @ObservedObject var hub: AudioHub
    @ObservedObject var splitter: SplitterSession
    @State private var address = ""
    @State private var secret = ""
    @State private var showSetup = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 12) {
                Button(action: {
                    if let file = self.hub.files[0] { self.splitter.split(file) }
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "scissors")
                        Text("Split song into parts").font(.system(size: 12.5, weight: .bold))
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(hub.files[0] == nil || splitter.isWorking || !splitter.isConfigured)
                .help("Splits the song in the Backing track row into backing, rhythm and vocals")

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
                Button(action: {
                    self.address = self.splitter.address
                    self.secret = ""
                    self.showSetup.toggle()
                }) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14))
                }
                .buttonStyle(PlainButtonStyle())
                .foregroundColor(splitter.isConfigured ? Theme.dim : Theme.warn)
                .help("Splitter address and secret")
            }
            if showSetup || !splitter.isConfigured {
                HStack(spacing: 8) {
                    StudioTextField(placeholder: "Splitter address, e.g. http://my-mac.local:8765", text: $address)
                    StudioSecureField(placeholder: splitter.hasSecret ? "secret saved; type to replace" : "secret", text: $secret)
                        .frame(width: 200)
                    Button("Save") {
                        self.splitter.configure(address: self.address, secret: self.secret)
                        self.secret = ""
                        self.showSetup = false
                    }
                }
                .onAppear { self.address = self.splitter.address }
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

            StudioSlider(
                value: Binding(get: { Double(state.volume) }, set: { self.hub.setVolume(Float($0), slot: slot) }),
                range: 0...1,
                trackHeight: 4.5,
                thumbSize: 13
            )
            .frame(width: 110)
            .help("Click volume")
        }
        .frame(height: 30)
    }
}

private struct DevicesRow: View {
    @ObservedObject var hub: AudioHub
    @ObservedObject var levels: MicLevels

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Plays through")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Theme.dim)
                deviceDropdown(
                    choice: hub.outputChoice,
                    automatic: hub.resolvedOutputName,
                    names: hub.devices.filter { $0.outputChannels > 0 }.map { $0.name },
                    set: { self.hub.setOutputDevice($0) }
                )
            }
            .frame(width: 240, alignment: .leading)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    StudioCheckbox(
                        title: "Mic meter",
                        isOn: Binding(get: { self.hub.meterOn }, set: { self.hub.setMeter(on: $0) }),
                        bold: true
                    )
                    deviceDropdown(
                        choice: hub.inputChoice,
                        automatic: hub.resolvedInputName,
                        names: hub.devices.filter { $0.inputChannels > 0 }.map { $0.name },
                        set: { self.hub.setInputDevice($0) }
                    )
                    .frame(width: 224)
                }
                MeterBar(label: "L  Mic 1", level: levels.left, clipping: levels.clipLeft, active: hub.meterOn)
                MeterBar(label: "R  Mic 2", level: levels.right, clipping: levels.clipRight, active: hub.meterOn)
            }
        }
    }

    private func deviceDropdown(choice: String, automatic: String, names: [String], set: @escaping (String) -> Void) -> some View {
        var options = [StudioDropdown<String>.Option(value: "", label: "Automatic (\(automatic))")]
        for name in names {
            options.append(StudioDropdown.Option(value: name, label: name))
        }
        return StudioDropdown(
            selection: Binding(get: { choice }, set: set),
            options: options
        )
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
