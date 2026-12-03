import StudioBridgeCore
import SwiftUI

/// An 88-key strip (A-1 to C7 in Live's naming), drawn after the Yamaha P-125:
/// deep crimson felt above warm ivory & ebony keys, scale dots in amber/copper,
/// and held keys illuminated in warm studio amber.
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
        let blackWidth = whiteWidth * 0.60
        let felt: CGFloat = 3.5
        let keysHeight = size.height - 6 - felt
        let dot = min(whiteWidth * 0.46, 7)

        return ZStack(alignment: .topLeading) {
            // The Yamaha P-125 red felt strip above the keys.
            Rectangle()
                .fill(Color(red: 0.72, green: 0.12, blue: 0.13))
                .frame(width: size.width, height: felt)
            HStack(spacing: 0) {
                ForEach(PianoStripView.whites, id: \.self) { note in
                    ZStack(alignment: .bottom) {
                        Rectangle()
                            .fill(self.held.contains(note) ? Theme.accent : Color(red: 0.96, green: 0.94, blue: 0.89))
                        Rectangle()
                            .stroke(Color.black.opacity(0.42), lineWidth: 0.5)
                        if self.key.contains(note) {
                            Circle()
                                .fill(self.held.contains(note) ? Theme.inkOnAccent : (self.key.isRoot(note) ? Theme.accentWarm : Theme.accent))
                                .frame(width: dot, height: dot)
                                .padding(.bottom, 4)
                        }
                    }
                    .frame(width: whiteWidth, height: keysHeight)
                }
            }
            .offset(y: felt)
            ForEach(PianoStripView.blacks, id: \.self) { note in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(self.held.contains(note) ? Theme.accentGold : Color(red: 0.08, green: 0.07, blue: 0.07))
                    if self.key.contains(note) {
                        Circle()
                            .fill(self.held.contains(note) ? Theme.inkOnAccent : (self.key.isRoot(note) ? Theme.accentWarm : Theme.accentGold))
                            .frame(width: dot * 0.8, height: dot * 0.8)
                            .padding(.bottom, 3)
                    }
                }
                .frame(width: blackWidth, height: keysHeight * 0.62)
                .offset(x: CGFloat(PianoStripView.whitesBelow(note)) * whiteWidth - blackWidth / 2, y: felt)
            }
            if let split = splitNote {
                // Left-hand (amber) and right-hand (Yamaha blue) zones, and the split point.
                Rectangle()
                    .fill(Theme.accentGold)
                    .frame(width: CGFloat(PianoStripView.whitesBelow(split)) * whiteWidth, height: 3)
                    .offset(y: felt + keysHeight + 3)
                Rectangle()
                    .fill(Theme.yamahaBlue)
                    .frame(width: size.width - CGFloat(PianoStripView.whitesBelow(split)) * whiteWidth, height: 3)
                    .offset(x: CGFloat(PianoStripView.whitesBelow(split)) * whiteWidth, y: felt + keysHeight + 3)
                Rectangle()
                    .fill(Theme.accentWarm)
                    .frame(width: 2, height: size.height)
                    .offset(x: CGFloat(PianoStripView.whitesBelow(split)) * whiteWidth - 1)
            }
        }
    }
}
