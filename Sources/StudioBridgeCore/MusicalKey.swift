import Foundation

public enum ScaleKind: String, Codable, CaseIterable {
    case major, minor, dorian, mixolydian, majorPentatonic, minorPentatonic, blues

    public var title: String {
        switch self {
        case .major: return "Major"
        case .minor: return "Minor"
        case .dorian: return "Dorian"
        case .mixolydian: return "Mixolydian"
        case .majorPentatonic: return "Major pentatonic"
        case .minorPentatonic: return "Minor pentatonic"
        case .blues: return "Blues"
        }
    }

    /// Semitones above the root.
    var intervals: [Int] {
        switch self {
        case .major: return [0, 2, 4, 5, 7, 9, 11]
        case .minor: return [0, 2, 3, 5, 7, 8, 10]
        case .dorian: return [0, 2, 3, 5, 7, 9, 10]
        case .mixolydian: return [0, 2, 4, 5, 7, 9, 10]
        case .majorPentatonic: return [0, 2, 4, 7, 9]
        case .minorPentatonic: return [0, 3, 5, 7, 10]
        case .blues: return [0, 3, 5, 6, 7, 10]
        }
    }
}

/// The song's key, used to light up "safe" notes on the on-screen keyboard.
public struct MusicalKey: Codable, Equatable {
    public static let rootNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// 0 = C ... 11 = B
    public var root: Int
    public var scale: ScaleKind

    public init(root: Int = 0, scale: ScaleKind = .major) {
        self.root = ((root % 12) + 12) % 12
        self.scale = scale
    }

    public func contains(_ note: UInt8) -> Bool {
        return scale.intervals.contains((Int(note) - root + 120) % 12)
    }

    public func isRoot(_ note: UInt8) -> Bool {
        return Int(note) % 12 == root
    }

    public var title: String {
        return MusicalKey.rootNames[root] + " " + scale.title
    }
}
