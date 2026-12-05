import AppKit
import StudioBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// The 4x4 pad grid, laid out like the Maschine Mikro MK3 itself:
/// pad 1 bottom-left, pad 16 top-right, with warm translucent silicone pads lit from the centre.
/// Switches cleanly between **Drums & FX** (play built-in vibe-matched kits or assign high-quality custom WAVs)
/// and **Control** (Ableton Live & StudioBridge transport/scene shortcuts + pad calibration).
struct PadDeckView: View {
    @ObservedObject var bridge: BridgeController
    @ObservedObject var hub: AudioHub
    @ObservedObject var session: SongSession
    @ObservedObject var recording: RecordingSession

    private enum DeckMode: Int, CaseIterable {
        case drums = 0
        case control = 1
    }

    @State private var mode: DeckMode = .drums
    @State private var kitStatus: String?

    private static let rows: [[Int]] = [
        [12, 13, 14, 15],
        [8, 9, 10, 11],
        [4, 5, 6, 7],
        [0, 1, 2, 3],
    ]

    private var modeItems: [StudioSegmented<DeckMode>.Item] {
        return [
            StudioSegmented.Item(.drums, "Drums & FX"),
            StudioSegmented.Item(.control, "Control"),
        ]
    }

    private var kitOptions: [StudioDropdown<Int>.Option] {
        return DrumKit.kits.map { StudioDropdown.Option(value: $0.program, label: $0.name) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Maschine Pads")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(Theme.ink)
                Spacer()
                StudioSegmented(selection: $mode, items: modeItems)
                    .frame(width: 176)
            }

            if mode == .drums {
                drumKitBar
            }

            VStack(spacing: 7) {
                ForEach(PadDeckView.rows, id: \.self) { row in
                    HStack(spacing: 7) {
                        ForEach(row, id: \.self) { index in
                            if self.mode == .drums {
                                self.drumPadCell(index)
                            } else {
                                PadCell(
                                    number: index + 1,
                                    title: self.bridge.config.padActions[index].title,
                                    color: self.actionColor(self.bridge.config.padActions[index]),
                                    isPressed: self.bridge.pressedPads.contains(index),
                                    isOn: self.isOn(self.bridge.config.padActions[index]),
                                    isLearnTarget: self.bridge.learningPad == index,
                                    isDimmed: self.bridge.learningPad != nil && self.bridge.learningPad != index,
                                    hasCustomSample: false,
                                    helpText: self.controlHelp(for: index)
                                )
                                .onTapGesture { self.bridge.tapPad(index) }
                            }
                        }
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))

            if mode == .drums {
                drumFooter
            } else {
                learnRow
            }
        }
        .onAppear {
            self.bridge.setDrumMode(self.mode == .drums)
        }
        .onChange(of: mode) { newMode in
            self.bridge.setDrumMode(newMode == .drums)
        }
        .onDisappear {
            self.bridge.setDrumMode(false)
        }
    }

    // MARK: - Drums & FX Mode

    private var drumKitBar: some View {
        HStack(spacing: 6) {
            StudioDropdown(
                selection: Binding(
                    get: { self.hub.currentDrumKit },
                    set: { program in
                        self.hub.setDrumKit(program)
                        self.recording.setDrumKit(program)
                        self.kitStatus = "Loaded \(DrumKit.kitName(program)) kit"
                    }
                ),
                options: kitOptions
            )
            .frame(width: 122)

            if let bp = session.blueprint {
                Button(action: {
                    let rec = DrumKit.recommendedKit(for: bp)
                    self.hub.setDrumKit(rec.program)
                    self.recording.setDrumKit(rec.program)
                    self.kitStatus = rec.reason
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles").foregroundColor(Theme.accentGold)
                        Text("Match Vibe")
                    }
                    .font(.system(size: 11, weight: .semibold))
                }
                .help("Pick the built-in kit that best matches \(bp.title)'s groove")
            }

            Spacer(minLength: 2)

            Button("Load Kit Folder…") {
                self.pickKitFolder()
            }
            .font(.system(size: 11, weight: .semibold))
            .help("Auto-assign a folder of high-quality WAV drum/FX samples (Maschine, Splice, Freesound) to your 16 pads")
        }
    }

    private func drumPadCell(_ index: Int) -> some View {
        let customURL = hub.customPadSamples[index]
        let label = customURL?.deletingPathExtension().lastPathComponent ?? DrumKit.pads[index].name
        return PadCell(
            number: index + 1,
            title: label,
            color: drumColor(for: index),
            isPressed: bridge.pressedPads.contains(index),
            isOn: customURL != nil,
            isLearnTarget: false,
            isDimmed: false,
            hasCustomSample: customURL != nil,
            helpText: customURL != nil
                ? "Custom sample: \(customURL!.lastPathComponent). Click to play · Right-click to change or reset."
                : "\(DrumKit.pads[index].name) (\(DrumKit.kitName(hub.currentDrumKit)) kit). Click to play · Right-click to load a custom WAV/FX sample."
        )
        .onTapGesture {
            self.hub.hitDrum(pad: index, velocity: 110)
        }
        .contextMenu {
            Button("Play \(label)") {
                self.hub.hitDrum(pad: index, velocity: 112)
            }
            Button("Assign custom WAV / FX sound…") {
                self.pickSample(for: index)
            }
            if customURL != nil {
                Divider()
                Button("Reset to built-in \(DrumKit.pads[index].name)") {
                    self.hub.setCustomPadSample(nil, for: index)
                    self.kitStatus = "Pad \(index + 1) reset to \(DrumKit.pads[index].name)"
                }
            }
        }
    }

    private var drumFooter: some View {
        HStack(spacing: 8) {
            if let status = kitStatus {
                Text(status)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.accentGold)
                    .lineLimit(1)
            } else {
                Text("Tap a pad to play · Right-click any pad to load a custom WAV or sound effect.")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if !hub.customPadSamples.isEmpty {
                Button("Reset Kit") {
                    self.hub.clearCustomPadSamples()
                    self.kitStatus = "Cleared custom pad samples"
                }
                .font(.system(size: 11))
            }
        }
    }

    private func pickSample(for pad: Int) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Assign to Pad \(pad + 1)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        hub.setCustomPadSample(url, for: pad)
        hub.hitDrum(pad: pad, velocity: 110)
        kitStatus = "Pad \(pad + 1) → \(url.deletingPathExtension().lastPathComponent)"
    }

    private func pickKitFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Load Kit Folder"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let count = hub.loadCustomKitFolder(folder)
        kitStatus = count > 0
            ? "Loaded \(count) custom sounds from \(folder.lastPathComponent)"
            : "No matching drum filenames (kick, snare, hat, clap…) found in \(folder.lastPathComponent)"
    }

    // MARK: - Control Mode

    private var learnRow: some View {
        HStack(spacing: 8) {
            if let pad = bridge.learningPad {
                Text("Press pad \(pad + 1) of 16 on the Maschine")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.warn)
                Spacer()
                Button("Cancel") { self.bridge.cancelLearning() }
            } else {
                Text("Only needed once if Maschine pads trigger the wrong slot.")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Learn pads") { self.bridge.startLearning() }
            }
        }
    }

    private func isOn(_ action: PadAction) -> Bool {
        switch action {
        case .karaokeMute: return bridge.vocalMuted
        case .teleprompterScroll: return bridge.lyricsScrolling
        default: return action.isArm && bridge.armed == action
        }
    }

    private func actionColor(_ action: PadAction) -> Color {
        switch action.group {
        case .transport: return Theme.good
        case .inputs: return Theme.accent
        case .console: return Theme.accentGold
        case .scenes: return Theme.yamahaBlue
        }
    }

    private func drumColor(for pad: Int) -> Color {
        switch pad {
        case 0, 15: return Theme.good          // Kicks
        case 1, 8, 9: return Theme.accent      // Snare / Clap / Rim
        case 2, 3, 7, 10: return Theme.accentGold // Hats & Cymbals
        default: return Theme.yamahaBlue       // Toms & Percussion / FX
        }
    }

    private func controlHelp(for index: Int) -> String {
        let action = bridge.config.padActions[index]
        if action.isLocal { return "Handled inside StudioBridge" }
        return "Sends note \(PadMapper.outputNote(forPad: index)) on channel \(PadMapper.outputChannel) to StudioBridge Control"
    }
}

private struct PadCell: View {
    let number: Int
    let title: String
    let color: Color
    let isPressed: Bool
    let isOn: Bool
    let isLearnTarget: Bool
    let isDimmed: Bool
    let hasCustomSample: Bool
    let helpText: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Warm cream-silicone pad base, matching the real Maschine Mikro MK3
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(red: 0.91, green: 0.87, blue: 0.81))
            // Centre-lit hardware LED glow
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(RadialGradient(
                    gradient: Gradient(colors: [
                        color.opacity(isPressed ? 0.98 : (isOn ? 0.86 : 0.48)),
                        color.opacity(isPressed ? 0.55 : 0.04),
                    ]),
                    center: .center, startRadius: 2, endRadius: isPressed || isOn ? 68 : 44
                ))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(
                    isLearnTarget ? Theme.warn : (isOn ? Color.white : Color.black.opacity(0.38)),
                    lineWidth: isOn || isLearnTarget ? 2.5 : 1
                )
            (Text("\(number) ").font(.system(size: 10, weight: .heavy))
             + Text(hasCustomSample ? "★ " : "").font(.system(size: 9.5, weight: .bold))
             + Text(title).font(.system(size: 10, weight: .semibold)))
                .foregroundColor(Color(red: 0.12, green: 0.10, blue: 0.08).opacity(0.86))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 6)
                .padding(.top, 5)
        }
        .frame(height: 68)
        .opacity(isDimmed ? 0.32 : 1)
        .contentShape(Rectangle())
        .help(helpText)
    }
}
