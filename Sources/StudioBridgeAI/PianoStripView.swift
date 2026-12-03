import StudioBridgeCore
import SwiftUI

/// An 88-key strip (A-1 to C7 in Live's naming). Notes in the song's key are tinted, held keys
/// are filled, and a marker shows where the keyboard is split.
struct PianoStripView: View {
    let held: Set<UInt8>
    let key: MusicalKey
    /// nil when the split is off.
    let splitNote: UInt8?

    private static let range: ClosedRange<UInt8> = 21...108
    private static let whites: [UInt8] = range.filter { !PianoStripView.isBlack($0) }
    private static let blacks: [UInt8] = range.filter { PianoStripView.isBlack($0) }

    private static func isBlack(_ note: UInt8) -> Bool {
        return [1, 3, 6, 8, 10].contains(Int(note) % 12)
    }

    /// Number of white keys below a note: its left edge, in white-key widths.
    private static func whitesBelow(_ note: UInt8) -> Int {
        return whites.filter { $0 < note }.count
    }

    var body: some View {
        GeometryReader { geometry in
            self.strip(size: geometry.size)
        }
    }

    private func strip(size: CGSize) -> some View {
        let whiteWidth = size.width / CGFloat(PianoStripView.whites.count)
        let blackWidth = whiteWidth * 0.62
        let keysHeight = size.height - 5

        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(PianoStripView.whites, id: \.self) { note in
                    Rectangle()
                        .fill(self.whiteColor(note))
                        .overlay(Rectangle().stroke(Color.black.opacity(0.4), lineWidth: 0.5))
                        .frame(width: whiteWidth, height: keysHeight)
                }
            }
            ForEach(PianoStripView.blacks, id: \.self) { note in
                Rectangle()
                    .fill(self.blackColor(note))
                    .frame(width: blackWidth, height: keysHeight * 0.6)
                    .offset(x: CGFloat(PianoStripView.whitesBelow(note)) * whiteWidth - blackWidth / 2)
            }
            if let split = splitNote {
                // Left-hand zone bar and the split line.
                Rectangle()
                    .fill(Color.orange)
                    .frame(width: CGFloat(PianoStripView.whitesBelow(split)) * whiteWidth, height: 3)
                    .offset(y: keysHeight + 2)
                Rectangle()
                    .fill(Color.blue)
                    .frame(width: size.width - CGFloat(PianoStripView.whitesBelow(split)) * whiteWidth, height: 3)
                    .offset(x: CGFloat(PianoStripView.whitesBelow(split)) * whiteWidth, y: keysHeight + 2)
                Rectangle()
                    .fill(Color.red)
                    .frame(width: 2, height: size.height)
                    .offset(x: CGFloat(PianoStripView.whitesBelow(split)) * whiteWidth - 1)
            }
        }
    }

    private func whiteColor(_ note: UInt8) -> Color {
        if held.contains(note) { return Color.accentColor }
        if key.contains(note) { return Color(red: 0.72, green: 0.92, blue: 0.74) }
        return Color.white
    }

    private func blackColor(_ note: UInt8) -> Color {
        if held.contains(note) { return Color.accentColor }
        if key.contains(note) { return Color(red: 0.12, green: 0.50, blue: 0.22) }
        return Color.black
    }
}
