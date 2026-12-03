import Foundation

/// How loud the guide vocal is.
public enum KaraokeMode: String, Codable, CaseIterable {
    case full, practice, karaoke

    public var title: String {
        switch self {
        case .full: return "Listen"
        case .practice: return "Practice"
        case .karaoke: return "Karaoke"
        }
    }

    public var detail: String {
        switch self {
        case .full: return "Vocals at full volume"
        case .practice: return "Vocals at 30%"
        case .karaoke: return "Vocals off"
        }
    }

    public var vocalGain: Float {
        switch self {
        case .full: return 1
        case .practice: return 0.3
        case .karaoke: return 0
        }
    }
}

/// The four deck slots, in order.
public enum StemKind: Int, CaseIterable {
    case backing, rhythm, vocals, metronome

    public var title: String {
        switch self {
        case .backing: return "Backing track"
        case .rhythm: return "Bass / drums / loop"
        case .vocals: return "Vocals"
        case .metronome: return "Metronome"
        }
    }
}

public struct StemState: Equatable {
    public var volume: Float = 1
    public var muted = false
    public var solo = false

    public init(volume: Float = 1, muted: Bool = false, solo: Bool = false) {
        self.volume = volume
        self.muted = muted
        self.solo = solo
    }
}

public enum DeckMath {
    public static let clipThreshold: Float = 0.944   // -0.5 dBFS

    /// The gain each slot actually plays at, from its fader, mute, solo and the karaoke mode.
    public static func gains(stems: [StemState], mode: KaraokeMode) -> [Float] {
        let anySolo = stems.contains { $0.solo }
        return stems.enumerated().map { index, stem in
            if stem.muted || (anySolo && !stem.solo) { return 0 }
            let gain = min(max(stem.volume, 0), 1)
            return index == StemKind.vocals.rawValue ? gain * mode.vocalGain : gain
        }
    }

    public static func barDuration(bpm: Int, beats: Int = 4) -> Double {
        return 60.0 / Double(max(bpm, 1)) * Double(beats)
    }

    /// One bar of metronome clicks, with a higher click on beat one.
    public static func clickBar(bpm: Int, sampleRate: Double, beats: Int = 4) -> [Float] {
        let framesPerBeat = Int((sampleRate * 60.0 / Double(max(bpm, 1))).rounded())
        var samples = [Float](repeating: 0, count: framesPerBeat * beats)
        for beat in 0..<beats {
            let frequency = beat == 0 ? 1500.0 : 1000.0
            let length = min(Int(sampleRate * 0.03), framesPerBeat)
            for frame in 0..<length {
                let time = Double(frame) / sampleRate
                let envelope = exp(-time * 150)
                samples[beat * framesPerBeat + frame] = Float(sin(2 * Double.pi * frequency * time) * envelope * 0.6)
            }
        }
        return samples
    }

    /// Below this level the meter bar stays empty, so the mixer's own background noise
    /// (measured at about -52 dBFS on the MG10XU) does not look like a signal.
    public static let meterGate: Float = -48

    /// How much of the meter bar to fill, 0...1. The bar covers -60...0 dBFS, so real signals
    /// move it generously; anything under the gate is drawn as silence.
    public static func meterFraction(_ linear: Float) -> Float {
        let level = decibels(linear)
        guard level > meterGate else { return 0 }
        return min((level + 60) / 60, 1)
    }

    /// Peak level in dBFS, floored at -60.
    public static func decibels(_ linear: Float) -> Float {
        guard linear > 0.001 else { return -60 }
        return max(-60, 20 * log10(linear))
    }

    public static func timeText(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds))
        return "\(whole / 60):" + (whole % 60 < 10 ? "0" : "") + "\(whole % 60)"
    }
}

/// The deck's saved state.
public struct DeckSettings: Codable, Equatable {
    /// File paths for the three audio slots; an empty string is an empty slot.
    public var stemPaths = ["", "", ""]
    /// Fader positions for the four slots.
    public var volumes: [Float] = [1, 1, 1, 0.7]
    public var metronomeOn = false
    public var bpm = 100
    public var countIn = false
    /// Key shift in semitones, -6...6.
    public var pitch = 0
    public var meterOn = false
    /// Chosen device names; empty means automatic (the mixer if present, else the system default).
    public var outputDevice = ""
    public var inputDevice = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = DeckSettings()
        stemPaths = try values.decodeIfPresent([String].self, forKey: .stemPaths) ?? fallback.stemPaths
        volumes = try values.decodeIfPresent([Float].self, forKey: .volumes) ?? fallback.volumes
        metronomeOn = try values.decodeIfPresent(Bool.self, forKey: .metronomeOn) ?? fallback.metronomeOn
        bpm = try values.decodeIfPresent(Int.self, forKey: .bpm) ?? fallback.bpm
        countIn = try values.decodeIfPresent(Bool.self, forKey: .countIn) ?? fallback.countIn
        pitch = try values.decodeIfPresent(Int.self, forKey: .pitch) ?? fallback.pitch
        meterOn = try values.decodeIfPresent(Bool.self, forKey: .meterOn) ?? fallback.meterOn
        outputDevice = try values.decodeIfPresent(String.self, forKey: .outputDevice) ?? fallback.outputDevice
        inputDevice = try values.decodeIfPresent(String.self, forKey: .inputDevice) ?? fallback.inputDevice
        sanitize()
    }

    public mutating func sanitize() {
        let fallback = DeckSettings()
        if stemPaths.count != 3 { stemPaths = fallback.stemPaths }
        if volumes.count != 4 { volumes = fallback.volumes }
        volumes = volumes.map { min(max($0, 0), 1) }
        bpm = min(max(bpm, 40), 240)
        pitch = min(max(pitch, -6), 6)
    }
}
