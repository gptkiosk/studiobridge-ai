import AppKit
import StudioBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// The karaoke deck: transport, vocal mode, key shift, the four slots, and the mic meter.
struct DeckView: View {
    @ObservedObject var hub: AudioHub

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    TransportRow(hub: hub, clock: hub.clock)
                    HStack(spacing: 16) {
                        Picker("", selection: Binding(get: { self.hub.mode }, set: { self.hub.setMode($0) })) {
                            ForEach(KaraokeMode.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(SegmentedPickerStyle())
                        .labelsHidden()
                        .frame(width: 280)
                        Text(hub.mode.detail)
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Stepper(value: Binding(get: { self.hub.pitch }, set: { self.hub.setPitch($0) }), in: -6...6) {
                            Text("Key \(pitchText)")
                        }
                        .help("Shifts the song's key without changing its speed")
                    }
                }
            }

            Card {
                VStack(spacing: 8) {
                    ForEach(0..<AudioHub.audioSlots, id: \.self) { slot in
                        StemRow(hub: self.hub, slot: slot)
                    }
                    Divider()
                    MetronomeRow(hub: hub)
                }
            }

            Card {
                DevicesRow(hub: hub, levels: hub.levels)
            }

            if let message = hub.message {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    Text(message).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Dismiss") { self.hub.message = nil }
                }
                .font(.subheadline)
            }
            Spacer(minLength: 0)
        }
    }

    private var pitchText: String {
        if hub.pitch == 0 { return "original" }
        return (hub.pitch > 0 ? "+" : "") + "\(hub.pitch)"
    }
}

private struct TransportRow: View {
    @ObservedObject var hub: AudioHub
    @ObservedObject var clock: PlaybackClock
    /// The slider's value while it is being dragged.
    @State private var scrub: Double?

    var body: some View {
        HStack(spacing: 10) {
            Button(action: { self.hub.togglePlay() }) {
                Image(systemName: hub.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18))
                    .frame(width: 34, height: 26)
            }
            .disabled(!hub.canPlay)
            .help(hub.isPlaying ? "Pause" : "Play")
            Button(action: { self.hub.stop() }) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 14))
                    .frame(width: 26, height: 26)
            }
            .help("Stop and go back to the start")

            Text(clock.countingIn ? "Count-in" : DeckMath.timeText(scrub ?? clock.position))
                .font(.system(size: 13, design: .monospaced))
                .frame(width: 62, alignment: .trailing)
            Slider(
                value: Binding(get: { self.scrub ?? self.clock.position }, set: { self.scrub = $0 }),
                in: 0...max(hub.duration, 1),
                onEditingChanged: { editing in
                    if !editing, let target = self.scrub {
                        self.hub.seek(to: target)
                        self.scrub = nil
                    }
                }
            )
            .disabled(hub.duration == 0)
            Text(DeckMath.timeText(hub.duration))
                .font(.system(size: 13, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 44, alignment: .leading)
        }
    }
}

private struct StemRow: View {
    @ObservedObject var hub: AudioHub
    let slot: Int
    @State private var isTargeted = false

    var body: some View {
        let state = hub.stems[slot]
        return HStack(spacing: 10) {
            Text(StemKind(rawValue: slot)?.title ?? "")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 130, alignment: .leading)
            fileArea
            ToggleChip(label: "M", isOn: state.muted, color: .red, help: "Mute") {
                self.hub.setMuted(!state.muted, slot: self.slot)
            }
            ToggleChip(label: "S", isOn: state.solo, color: .yellow, help: "Solo") {
                self.hub.setSolo(!state.solo, slot: self.slot)
            }
            Slider(value: Binding(get: { Double(state.volume) }, set: { self.hub.setVolume(Float($0), slot: self.slot) }), in: 0...1)
                .frame(width: 110)
                .help("Volume")
        }
        .frame(height: 34)
    }

    private var fileArea: some View {
        HStack(spacing: 6) {
            if let url = hub.files[slot] {
                // Drag this badge onto an Ableton Live track or into the Finder.
                HStack(spacing: 5) {
                    Image(systemName: "waveform")
                    Text(url.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.22)))
                .onDrag { NSItemProvider(object: url as NSURL) }
                .help("Drag onto an Ableton Live track")
                Spacer(minLength: 0)
                Button(action: { self.hub.clear(slot: self.slot) }) {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(PlainButtonStyle())
                .foregroundColor(.secondary)
                .help("Remove this file")
            } else {
                Text("Drop an audio file here")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Spacer(minLength: 0)
                Button("Choose…") { self.chooseFile() }
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .stroke(isTargeted ? Color.accentColor : Color(NSColor.separatorColor),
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

private struct MetronomeRow: View {
    @ObservedObject var hub: AudioHub

    var body: some View {
        let slot = AudioHub.metronomeSlot
        let state = hub.stems[slot]
        return HStack(spacing: 14) {
            Toggle(isOn: Binding(get: { !state.muted }, set: { self.hub.setMuted(!$0, slot: slot) })) {
                Text("Metronome").font(.system(size: 13, weight: .semibold))
            }
            .frame(width: 130, alignment: .leading)
            Stepper(value: Binding(get: { self.hub.bpm }, set: { self.hub.setBPM($0) }), in: 40...240) {
                Text("\(hub.bpm) BPM").font(.system(size: 13, design: .monospaced))
            }
            Toggle("One-bar count-in", isOn: Binding(get: { self.hub.countIn }, set: { self.hub.setCountIn($0) }))
            Spacer()
            Slider(value: Binding(get: { Double(state.volume) }, set: { self.hub.setVolume(Float($0), slot: slot) }), in: 0...1)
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
            VStack(alignment: .leading, spacing: 4) {
                Text("Plays through").font(.caption).foregroundColor(.secondary)
                devicePicker(
                    choice: hub.outputChoice,
                    automatic: hub.resolvedOutputName,
                    names: hub.devices.filter { $0.outputChannels > 0 }.map { $0.name },
                    set: { self.hub.setOutputDevice($0) }
                )
            }
            .frame(width: 230, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Toggle("Mic meter", isOn: Binding(get: { self.hub.meterOn }, set: { self.hub.setMeter(on: $0) }))
                    devicePicker(
                        choice: hub.inputChoice,
                        automatic: hub.resolvedInputName,
                        names: hub.devices.filter { $0.inputChannels > 0 }.map { $0.name },
                        set: { self.hub.setInputDevice($0) }
                    )
                    .frame(width: 200)
                }
                MeterBar(label: "L  Mic 1", level: levels.left, clipping: levels.clipLeft, active: hub.meterOn)
                MeterBar(label: "R  Mic 2", level: levels.right, clipping: levels.clipRight, active: hub.meterOn)
            }
        }
    }

    private func devicePicker(choice: String, automatic: String, names: [String], set: @escaping (String) -> Void) -> some View {
        Picker("", selection: Binding(get: { choice }, set: set)) {
            Text("Automatic (\(automatic))").tag("")
            ForEach(names, id: \.self) { name in
                Text(name).tag(name)
            }
        }
        .labelsHidden()
    }
}

private struct MeterBar: View {
    let label: String
    let level: Float
    let clipping: Bool
    let active: Bool

    var body: some View {
        let decibels = DeckMath.decibels(level)
        return HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 62, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.gray.opacity(0.25))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(self.barColor(decibels))
                        .frame(width: geometry.size.width * CGFloat(DeckMath.meterFraction(self.level)))
                }
            }
            .frame(height: 9)
            Text(active ? (decibels <= -60 ? "  -∞" : String(format: "%4.0f", decibels)) + " dB" : "off")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 58, alignment: .trailing)
            Text("CLIP")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color.red))
                .opacity(clipping ? 1 : 0.12)
        }
    }

    private func barColor(_ decibels: Float) -> Color {
        if decibels > -3 { return .red }
        if decibels > -12 { return .yellow }
        return .green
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
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(isOn ? .black : .primary)
                .frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(isOn ? color : Color.gray.opacity(0.25)))
        }
        .buttonStyle(PlainButtonStyle())
        .help(help)
    }
}
