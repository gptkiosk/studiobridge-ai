import Foundation

/// What a pad does. The order of `defaultLayout` follows the pad numbers printed on the Maschine
/// (pad 1 is bottom-left, pad 16 is top-right).
public enum PadAction: String, Codable, CaseIterable {
    case playStop, record, captureMIDI, teleprompterScroll
    case armMic1, armMic2, armKeys, karaokeMute
    case scene1, scene2, scene3, scene4, scene5, scene6, scene7, scene8

    public enum Group {
        case transport, inputs, scenes, console
    }

    public static let defaultLayout: [PadAction] = [
        .playStop, .record, .captureMIDI, .teleprompterScroll,   // pads 1-4
        .armMic1, .armMic2, .armKeys, .karaokeMute,              // pads 5-8
        .scene1, .scene2, .scene3, .scene4,                      // pads 9-12
        .scene5, .scene6, .scene7, .scene8,                      // pads 13-16
    ]

    public var title: String {
        switch self {
        case .playStop: return "Play / Stop"
        case .record: return "Record"
        case .captureMIDI: return "Capture"
        case .teleprompterScroll: return "Lyrics Scroll"
        case .armMic1: return "Mic 1 Lead"
        case .armMic2: return "Mic 2 Harmony"
        case .armKeys: return "Piano"
        case .karaokeMute: return "Vocal Mute"
        case .scene1: return "Intro"
        case .scene2: return "Verse 1"
        case .scene3: return "Chorus 1"
        case .scene4: return "Verse 2"
        case .scene5: return "Chorus 2"
        case .scene6: return "Bridge"
        case .scene7: return "Solo"
        case .scene8: return "Outro"
        }
    }

    public var group: Group {
        switch self {
        case .playStop, .record, .captureMIDI: return .transport
        case .armMic1, .armMic2, .armKeys: return .inputs
        case .teleprompterScroll, .karaokeMute: return .console
        default: return .scenes
        }
    }

    /// Handled inside StudioBridge and never sent to Live.
    public var isLocal: Bool {
        return group == .console
    }

    public var isArm: Bool {
        return group == .inputs
    }
}

/// Translates whatever notes the hardware pads send into one fixed set of notes for Live:
/// pad 1...16 becomes note 36...51 on channel 16 of the "StudioBridge Control" port.
/// Live's MIDI map therefore stays valid even if the controller's own template changes.
///
/// Pad aftertouch is dropped: it would flood Live and confuse its MIDI-map mode.
public final class PadMapper {
    public static let outputChannel: UInt8 = 16
    public static let firstOutputNote: UInt8 = 36
    public static let padCount = 16
    /// The notes the Mikro MK3 pads send with its stock MIDI template (confirmed on the real unit).
    public static let defaultNotes: [UInt8] = Array(12..<28)

    private let lock = NSLock()
    private var notes: [UInt8]
    private var actions: [PadAction]
    private var silent = false

    public init(notes: [UInt8] = PadMapper.defaultNotes, actions: [PadAction] = PadAction.defaultLayout) {
        self.notes = notes
        self.actions = actions
    }

    public func update(notes: [UInt8], actions: [PadAction]) {
        lock.lock(); defer { lock.unlock() }
        self.notes = notes
        self.actions = actions
    }

    /// While the pads are being learned nothing is sent to Live.
    public func setSilent(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        silent = value
    }

    /// 0-based pad index for a hardware note.
    public func padIndex(forNote note: UInt8) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return notes.firstIndex(of: note)
    }

    public static func outputNote(forPad index: Int) -> UInt8 {
        return firstOutputNote + UInt8(index)
    }

    /// CoreMIDI thread: the messages to send to Live for one hardware message.
    public func process(_ message: MIDIMessage) -> [MIDIMessage] {
        lock.lock(); defer { lock.unlock() }
        guard !silent else { return [] }
        switch message {
        case let .noteOn(_, note, _):
            guard let index = notes.firstIndex(of: note), index < actions.count, !actions[index].isLocal else { return [] }
            return [.noteOn(channel: PadMapper.outputChannel, note: PadMapper.outputNote(forPad: index), velocity: 127)]
        case let .noteOff(_, note, _):
            guard let index = notes.firstIndex(of: note), index < actions.count, !actions[index].isLocal else { return [] }
            return [.noteOff(channel: PadMapper.outputChannel, note: PadMapper.outputNote(forPad: index), velocity: 0)]
        case let .controlChange(_, controller, value):
            // The rotary encoder and any buttons that send controllers.
            return [.controlChange(channel: PadMapper.outputChannel, controller: controller, value: value)]
        case .polyPressure, .channelPressure, .pitchBend, .programChange:
            return []
        }
    }
}
