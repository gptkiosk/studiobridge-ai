import StudioBridgeCore
import SwiftUI

/// The 4x4 pad grid, laid out like the Maschine Mikro MK3 itself:
/// pad 1 bottom-left, pad 16 top-right, with warm translucent silicone pads lit from the centre.
struct PadDeckView: View {
    @ObservedObject var bridge: BridgeController

    private static let rows: [[Int]] = [
        [12, 13, 14, 15],
        [8, 9, 10, 11],
        [4, 5, 6, 7],
        [0, 1, 2, 3],
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Maschine Pads")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(Theme.ink)
                Spacer()
                Text("4 × 4")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(Theme.faint)
            }
            VStack(spacing: 7) {
                ForEach(PadDeckView.rows, id: \.self) { row in
                    HStack(spacing: 7) {
                        ForEach(row, id: \.self) { index in
                            PadCell(
                                number: index + 1,
                                action: self.bridge.config.padActions[index],
                                isPressed: self.bridge.pressedPads.contains(index),
                                isOn: self.isOn(self.bridge.config.padActions[index]),
                                isLearnTarget: self.bridge.learningPad == index,
                                isDimmed: self.bridge.learningPad != nil && self.bridge.learningPad != index
                            )
                            .onTapGesture { self.bridge.tapPad(index) }
                        }
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surfaceWell))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
            learnRow
        }
    }

    private var learnRow: some View {
        HStack(spacing: 8) {
            if let pad = bridge.learningPad {
                Text("Press pad \(pad + 1) of 16 on the Maschine")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.warn)
                Spacer()
                Button("Cancel") { self.bridge.cancelLearning() }
            } else {
                Text("Pads not matching? Teach the app your layout.")
                    .font(.system(size: 11.5))
                    .foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Learn pads") { self.bridge.startLearning() }
            }
        }
    }

    /// Whether a pad shows its "on" ring.
    private func isOn(_ action: PadAction) -> Bool {
        switch action {
        case .karaokeMute: return bridge.vocalMuted
        case .teleprompterScroll: return bridge.lyricsScrolling
        default: return action.isArm && bridge.armed == action
        }
    }
}

private struct PadCell: View {
    let number: Int
    let action: PadAction
    let isPressed: Bool
    let isOn: Bool
    let isLearnTarget: Bool
    let isDimmed: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Warm cream-silicone pad base, matching the real Maschine Mikro MK3
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(red: 0.91, green: 0.87, blue: 0.81))
            // Centre-lit hardware LED glow
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(RadialGradient(
                    gradient: Gradient(colors: [
                        color.opacity(isPressed ? 0.98 : (isOn ? 0.88 : 0.48)),
                        color.opacity(isPressed ? 0.55 : 0.04),
                    ]),
                    center: .center, startRadius: 2, endRadius: isPressed || isOn ? 68 : 44
                ))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(
                    isLearnTarget ? Theme.warn : (isOn ? Color.white : Color.black.opacity(0.38)),
                    lineWidth: isOn || isLearnTarget ? 2.5 : 1
                )
            (Text("\(number)  ").font(.system(size: 10.5, weight: .heavy)) + Text(action.title).font(.system(size: 10.5, weight: .semibold)))
                .foregroundColor(Color(red: 0.12, green: 0.10, blue: 0.08).opacity(0.84))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 6)
                .padding(.top, 5)
        }
        .frame(height: 75)
        .opacity(isDimmed ? 0.32 : 1)
        .contentShape(Rectangle())
        .help(helpText)
    }

    private var color: Color {
        switch action.group {
        case .transport: return Theme.good
        case .inputs: return Theme.accent
        case .console: return Theme.accentGold
        case .scenes: return Theme.yamahaBlue
        }
    }

    private var helpText: String {
        if action.isLocal { return "Handled inside StudioBridge" }
        return "Sends note \(PadMapper.outputNote(forPad: number - 1)) on channel \(PadMapper.outputChannel) to StudioBridge Control"
    }
}
