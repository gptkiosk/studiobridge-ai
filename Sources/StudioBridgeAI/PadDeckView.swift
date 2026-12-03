import StudioBridgeCore
import SwiftUI

/// The 4x4 pad grid, laid out like the Maschine itself: pad 1 bottom-left, pad 16 top-right.
struct PadDeckView: View {
    @ObservedObject var bridge: BridgeController

    private static let rows: [[Int]] = [
        [12, 13, 14, 15],
        [8, 9, 10, 11],
        [4, 5, 6, 7],
        [0, 1, 2, 3],
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pads").font(.headline)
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
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.55)))
            learnRow
        }
    }

    private var learnRow: some View {
        HStack(spacing: 8) {
            if let pad = bridge.learningPad {
                Text("Press pad \(pad + 1) of 16 on the Maschine")
                    .font(.subheadline)
                    .foregroundColor(.orange)
                Spacer()
                Button("Cancel") { self.bridge.cancelLearning() }
            } else {
                Text("Pads not matching? Teach the app your layout.")
                    .font(.caption)
                    .foregroundColor(.secondary)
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
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color(red: 0.90, green: 0.87, blue: 0.83))
            // The light under the pad: soft at rest, bright when the pad is on or held.
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(RadialGradient(
                    gradient: Gradient(colors: [color.opacity(isPressed ? 1.0 : (isOn ? 0.9 : 0.5)), color.opacity(isPressed ? 0.55 : 0.0)]),
                    center: .center, startRadius: 2, endRadius: isPressed || isOn ? 70 : 46
                ))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(isLearnTarget ? Theme.warn : (isOn ? Color.white : Color.black.opacity(0.35)), lineWidth: isOn || isLearnTarget ? 3 : 1)
            (Text("\(number)  ").font(.system(size: 11, weight: .heavy)) + Text(action.title).font(.system(size: 11, weight: .semibold)))
                .foregroundColor(Color.black.opacity(0.78))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 7)
                .padding(.top, 6)
        }
        .frame(height: 76)
        .opacity(isDimmed ? 0.35 : 1)
        .contentShape(Rectangle())
        .help(helpText)
    }

    private var color: Color {
        switch action.group {
        case .transport: return Color(red: 0.20, green: 0.78, blue: 0.42)
        case .inputs: return Color(red: 1.00, green: 0.55, blue: 0.16)
        case .console: return Theme.accent
        case .scenes: return Color(red: 0.22, green: 0.58, blue: 1.00)
        }
    }

    private var helpText: String {
        if action.isLocal { return "Handled inside StudioBridge" }
        return "Sends note \(PadMapper.outputNote(forPad: number - 1)) on channel \(PadMapper.outputChannel) to StudioBridge Control"
    }
}
