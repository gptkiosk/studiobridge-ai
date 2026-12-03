import Foundation

public struct SplitSettings: Codable, Equatable {
    /// When off, the piano's messages pass through untouched.
    public var enabled = true
    /// The lowest note of the upper zone. 60 is C3 in Live's naming (middle C).
    public var splitNote: UInt8 = 60
    public var lowerChannel: UInt8 = 2
    public var upperChannel: UInt8 = 1
    /// Octave shift per zone, -2...2.
    public var lowerOctave = 0
    public var upperOctave = 0

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = SplitSettings()
        enabled = try values.decodeIfPresent(Bool.self, forKey: .enabled) ?? fallback.enabled
        splitNote = try values.decodeIfPresent(UInt8.self, forKey: .splitNote) ?? fallback.splitNote
        lowerChannel = try values.decodeIfPresent(UInt8.self, forKey: .lowerChannel) ?? fallback.lowerChannel
        upperChannel = try values.decodeIfPresent(UInt8.self, forKey: .upperChannel) ?? fallback.upperChannel
        lowerOctave = try values.decodeIfPresent(Int.self, forKey: .lowerOctave) ?? fallback.lowerOctave
        upperOctave = try values.decodeIfPresent(Int.self, forKey: .upperOctave) ?? fallback.upperOctave
        sanitize()
    }

    /// Clamps hand-edited values to ranges MIDI can express.
    public mutating func sanitize() {
        splitNote = min(splitNote, 127)
        lowerChannel = min(max(lowerChannel, 1), 16)
        upperChannel = min(max(upperChannel, 1), 16)
        lowerOctave = min(max(lowerOctave, -2), 2)
        upperOctave = min(max(upperOctave, -2), 2)
    }
}

/// Splits the piano into a lower zone (bass / chords) and an upper zone (lead), each on its own
/// MIDI channel with its own octave shift.
///
/// Every sounding note remembers where its Note On was sent, so its Note Off always goes to the
/// same channel and pitch even if the split point or octave is changed while the key is held.
/// That is what prevents stuck notes.
///
/// `process` runs on the CoreMIDI thread while settings change on the main thread; a lock keeps
/// the two apart.
public final class KeyboardSplitter {
    private struct Sounding {
        let channel: UInt8
        let note: UInt8
    }

    private let lock = NSLock()
    private var current: SplitSettings
    private var sounding: [UInt8: Sounding] = [:]   // keyed by the key pressed on the piano

    public init(settings: SplitSettings = SplitSettings()) {
        current = settings
        current.sanitize()
    }

    public var settings: SplitSettings {
        get {
            lock.lock(); defer { lock.unlock() }
            return current
        }
        set {
            lock.lock(); defer { lock.unlock() }
            current = newValue
            current.sanitize()
        }
    }

    public func process(_ message: MIDIMessage) -> [MIDIMessage] {
        lock.lock(); defer { lock.unlock() }
        guard current.enabled || !sounding.isEmpty else { return [message] }

        switch message {
        case let .noteOn(_, note, velocity):
            var output: [MIDIMessage] = []
            if let previous = sounding.removeValue(forKey: note) {
                // The same key again without a release in between: end the old note first.
                output.append(.noteOff(channel: previous.channel, note: previous.note, velocity: 0))
            }
            guard current.enabled else { return output + [message] }
            let lower = note < current.splitNote
            let shifted = Int(note) + 12 * (lower ? current.lowerOctave : current.upperOctave)
            guard shifted >= 0 && shifted <= 127 else { return output }   // shifted off the MIDI range
            let target = Sounding(channel: lower ? current.lowerChannel : current.upperChannel, note: UInt8(shifted))
            sounding[note] = target
            output.append(.noteOn(channel: target.channel, note: target.note, velocity: velocity))
            return output

        case let .noteOff(_, note, velocity):
            if let target = sounding.removeValue(forKey: note) {
                return [.noteOff(channel: target.channel, note: target.note, velocity: velocity)]
            }
            return current.enabled ? [] : [message]

        case let .polyPressure(_, note, pressure):
            if let target = sounding[note] {
                return [.polyPressure(channel: target.channel, note: target.note, pressure: pressure)]
            }
            return current.enabled ? [] : [message]

        case let .controlChange(_, controller, value):
            // Pedals and other controllers apply to both zones.
            guard current.enabled else { return [message] }
            return channels.map { .controlChange(channel: $0, controller: controller, value: value) }

        case let .pitchBend(_, value):
            guard current.enabled else { return [message] }
            return channels.map { .pitchBend(channel: $0, value: value) }

        case let .channelPressure(_, pressure):
            guard current.enabled else { return [message] }
            return channels.map { .channelPressure(channel: $0, pressure: pressure) }

        case .programChange:
            // Voice changes on the piano's panel should not change instruments in Live.
            return current.enabled ? [] : [message]
        }
    }

    /// Note Offs for everything still sounding, for example when the piano is unplugged.
    public func releaseAll() -> [MIDIMessage] {
        lock.lock(); defer { lock.unlock() }
        let output = sounding.values.map { MIDIMessage.noteOff(channel: $0.channel, note: $0.note, velocity: 0) }
        sounding.removeAll()
        return output
    }

    private var channels: [UInt8] {
        return current.lowerChannel == current.upperChannel
            ? [current.upperChannel]
            : [current.upperChannel, current.lowerChannel]
    }
}
