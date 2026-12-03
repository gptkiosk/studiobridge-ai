import Foundation

/// A decoded channel message. Channels are 1...16, as shown on hardware and in Ableton Live.
public enum MIDIMessage: Equatable {
    case noteOn(channel: UInt8, note: UInt8, velocity: UInt8)
    case noteOff(channel: UInt8, note: UInt8, velocity: UInt8)
    case controlChange(channel: UInt8, controller: UInt8, value: UInt8)
    case programChange(channel: UInt8, program: UInt8)
    case pitchBend(channel: UInt8, value: Int)
    case channelPressure(channel: UInt8, pressure: UInt8)
    case polyPressure(channel: UInt8, note: UInt8, pressure: UInt8)

    /// The raw bytes for this message.
    public var bytes: [UInt8] {
        switch self {
        case let .noteOn(channel, note, velocity):
            return [0x90 | (channel - 1), note, velocity]
        case let .noteOff(channel, note, velocity):
            return [0x80 | (channel - 1), note, velocity]
        case let .controlChange(channel, controller, value):
            return [0xB0 | (channel - 1), controller, value]
        case let .programChange(channel, program):
            return [0xC0 | (channel - 1), program]
        case let .pitchBend(channel, value):
            let raw = UInt16(max(0, min(16383, value + 8192)))
            return [0xE0 | (channel - 1), UInt8(raw & 0x7F), UInt8((raw >> 7) & 0x7F)]
        case let .channelPressure(channel, pressure):
            return [0xD0 | (channel - 1), pressure]
        case let .polyPressure(channel, note, pressure):
            return [0xA0 | (channel - 1), note, pressure]
        }
    }

    /// A short line for the on-screen monitor.
    public var summary: String {
        switch self {
        case let .noteOn(channel, note, velocity):
            return "Note On   \(MIDINote.name(note)) (\(note))  vel \(velocity)  ch \(channel)"
        case let .noteOff(channel, note, _):
            return "Note Off  \(MIDINote.name(note)) (\(note))  ch \(channel)"
        case let .controlChange(channel, controller, value):
            return "CC \(controller) = \(value)  ch \(channel)"
        case let .programChange(channel, program):
            return "Program \(program)  ch \(channel)"
        case let .pitchBend(channel, value):
            return "Pitch bend \(value)  ch \(channel)"
        case let .channelPressure(channel, pressure):
            return "Pressure \(pressure)  ch \(channel)"
        case let .polyPressure(channel, note, pressure):
            return "Key pressure \(MIDINote.name(note)) = \(pressure)  ch \(channel)"
        }
    }
}

public enum MIDINote {
    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// Note name using the Yamaha / Ableton Live convention, where note 60 (middle C) is C3.
    public static func name(_ note: UInt8) -> String {
        return names[Int(note) % 12] + String(Int(note) / 12 - 2)
    }
}

public enum MIDIParser {
    /// Decodes the channel messages in one packet's bytes.
    /// System real-time bytes (clock, active sensing) and SysEx are skipped; a Note On with
    /// velocity 0 is reported as a Note Off, which is what it means.
    public static func parse(_ packet: [UInt8]) -> [MIDIMessage] {
        // Real-time bytes are one byte long and may sit anywhere, even between the data bytes
        // of another message, so they are removed before decoding.
        let bytes = packet.filter { $0 < 0xF8 }
        var messages: [MIDIMessage] = []
        var index = 0
        var runningStatus: UInt8 = 0

        while index < bytes.count {
            var status = bytes[index]
            if status == 0xF0 {              // SysEx: skip to the terminator
                index += 1
                while index < bytes.count && bytes[index] != 0xF7 { index += 1 }
                index += 1
                runningStatus = 0
                continue
            }
            if status >= 0xF1 {              // other system common: skip the status and its data
                index += 1
                while index < bytes.count && bytes[index] < 0x80 { index += 1 }
                runningStatus = 0
                continue
            }
            if status >= 0x80 {
                runningStatus = status
                index += 1
            } else {
                guard runningStatus != 0 else { index += 1; continue }
                status = runningStatus       // data byte reusing the previous status
            }

            let kind = status & 0xF0
            let channel = (status & 0x0F) + 1
            let needed = (kind == 0xC0 || kind == 0xD0) ? 1 : 2
            guard index + needed <= bytes.count else { break }
            let first = bytes[index] & 0x7F
            let second = needed == 2 ? bytes[index + 1] & 0x7F : 0
            index += needed

            switch kind {
            case 0x80: messages.append(.noteOff(channel: channel, note: first, velocity: second))
            case 0x90:
                if second == 0 {
                    messages.append(.noteOff(channel: channel, note: first, velocity: 0))
                } else {
                    messages.append(.noteOn(channel: channel, note: first, velocity: second))
                }
            case 0xA0: messages.append(.polyPressure(channel: channel, note: first, pressure: second))
            case 0xB0: messages.append(.controlChange(channel: channel, controller: first, value: second))
            case 0xC0: messages.append(.programChange(channel: channel, program: first))
            case 0xD0: messages.append(.channelPressure(channel: channel, pressure: first))
            case 0xE0: messages.append(.pitchBend(channel: channel, value: (Int(second) << 7 | Int(first)) - 8192))
            default: break
            }
        }
        return messages
    }
}
