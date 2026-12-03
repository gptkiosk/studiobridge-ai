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
            VStack(spacing: 6) {
                ForEach(PadDeckView.rows, id: \.self) { row in
                    HStack(spacing: 6) {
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
            RoundedRectangle(cornerRadius: 8)
                .fill(color.opacity(isPressed ? 1.0 : (isOn ? 0.75 : 0.32)))
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderColor, lineWidth: isOn || isLearnTarget ? 3 : 1)
            Text("\(number)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(.secondary)
                .padding(5)
            Text(action.title)
                .font(.system(size: 12, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 72)
        .opacity(isDimmed ? 0.35 : 1)
        .contentShape(Rectangle())
        .help(helpText)
    }

    private var color: Color {
        switch action.group {
        case .transport: return .green
        case .inputs: return .orange
        case .console: return .purple
        case .scenes: return .blue
        }
    }

    private var borderColor: Color {
        if isLearnTarget { return .orange }
        return isOn ? Color.primary : color.opacity(0.6)
    }

    private var helpText: String {
        if action.isLocal { return "Handled inside StudioBridge" }
        return "Sends note \(PadMapper.outputNote(forPad: number - 1)) on channel \(PadMapper.outputChannel) to StudioBridge Control"
    }
}
