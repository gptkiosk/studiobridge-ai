import CoreMIDI
import XCTest
@testable import StudioBridgeCore

final class MIDIParserTests: XCTestCase {
    func testNoteOnAndOff() {
        XCTAssertEqual(MIDIParser.parse([0x90, 60, 100]), [.noteOn(channel: 1, note: 60, velocity: 100)])
        XCTAssertEqual(MIDIParser.parse([0x81, 60, 64]), [.noteOff(channel: 2, note: 60, velocity: 64)])
    }

    func testNoteOnWithZeroVelocityIsNoteOff() {
        XCTAssertEqual(MIDIParser.parse([0x90, 36, 0]), [.noteOff(channel: 1, note: 36, velocity: 0)])
    }

    func testSeveralMessagesInOnePacketAndRunningStatus() {
        XCTAssertEqual(
            MIDIParser.parse([0x90, 60, 90, 64, 80, 0xB0, 64, 127]),
            [
                .noteOn(channel: 1, note: 60, velocity: 90),
                .noteOn(channel: 1, note: 64, velocity: 80),
                .controlChange(channel: 1, controller: 64, value: 127),
            ]
        )
    }

    func testRealTimeAndSysExAreSkipped() {
        XCTAssertEqual(MIDIParser.parse([0xFE]), [])
        XCTAssertEqual(MIDIParser.parse([0xF8, 0x90, 0xFE, 60, 1]), [.noteOn(channel: 1, note: 60, velocity: 1)])
        XCTAssertEqual(
            MIDIParser.parse([0xF0, 0x43, 0x10, 0xF7, 0xC0, 5]),
            [.programChange(channel: 1, program: 5)]
        )
    }

    func testTruncatedMessageIsDropped() {
        XCTAssertEqual(MIDIParser.parse([0x90, 60]), [])
    }

    func testPitchBendRoundTrip() {
        XCTAssertEqual(MIDIParser.parse([0xE0, 0x00, 0x40]), [.pitchBend(channel: 1, value: 0)])
        for value in [-8192, -1, 0, 1, 8191] {
            let message = MIDIMessage.pitchBend(channel: 3, value: value)
            XCTAssertEqual(MIDIParser.parse(message.bytes), [message])
        }
    }

    func testBytesRoundTrip() {
        let messages: [MIDIMessage] = [
            .noteOn(channel: 16, note: 127, velocity: 127),
            .noteOff(channel: 2, note: 0, velocity: 0),
            .controlChange(channel: 10, controller: 123, value: 0),
            .programChange(channel: 1, program: 9),
        ]
        for message in messages {
            XCTAssertEqual(MIDIParser.parse(message.bytes), [message])
        }
    }

    func testNoteNamesUseC3AsMiddleC() {
        XCTAssertEqual(MIDINote.name(60), "C3")
        XCTAssertEqual(MIDINote.name(36), "C1")
        XCTAssertEqual(MIDINote.name(21), "A-1")   // lowest key of an 88-key piano
        XCTAssertEqual(MIDINote.name(108), "C7")   // highest key
    }
}

final class AppConfigTests: XCTestCase {
    func testRoleMatching() {
        let config = AppConfig.default
        XCTAssertEqual(config.role(forPortNamed: "Digital Piano"), .piano)
        XCTAssertEqual(config.role(forPortNamed: "Yamaha P-125"), .piano)
        XCTAssertEqual(config.role(forPortNamed: "Maschine Mikro MK3"), .pads)
        XCTAssertEqual(config.role(forPortNamed: "MASCHINE MIKRO MK3 - Input"), .pads)
        XCTAssertNil(config.role(forPortNamed: "IAC Driver Bus 1"))
    }

    func testOwnVirtualPortsNeverMatch() {
        var config = AppConfig.default
        config.pianoNameMatches = ["StudioBridge"]
        XCTAssertNil(config.role(forPortNamed: "StudioBridge Keys"))
        XCTAssertNil(config.role(forPortNamed: "studiobridge control"))
    }

    func testMissingKeysFallBackToDefaults() throws {
        let json = Data(#"{"padsNameMatches": ["Launchpad"]}"#.utf8)
        let config = try JSONDecoder().decode(AppConfig.self, from: json)
        XCTAssertEqual(config.padsNameMatches, ["Launchpad"])
        XCTAssertEqual(config.keysPortName, AppConfig.default.keysPortName)
        XCTAssertEqual(config.pianoNameMatches, AppConfig.default.pianoNameMatches)
    }

    func testLoadWritesDefaultsThenReadsEdits() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("config.json")

        XCTAssertEqual(AppConfig.load(from: url), .default)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        var edited = AppConfig.default
        edited.controlPortName = "My Control"
        try edited.save(to: url)
        XCTAssertEqual(AppConfig.load(from: url), edited)
    }
}

final class PacketListTests: XCTestCase {
    func testPacketBytesSurviveARoundTrip() {
        let bytes: [UInt8] = [0x90, 60, 100, 0x80, 60, 0]
        var seen: [[UInt8]] = []
        MIDIManager.withPacketList(bytes) { seen = MIDIManager.packets(in: $0) }
        XCTAssertEqual(seen, [bytes])
    }

    func testSeveralPacketsAreAllRead() {
        let size = 512
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 4)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        var packet = MIDIPacketListInit(list)
        // Odd lengths and distinct timestamps exercise the padding between packets.
        packet = MIDIPacketListAdd(list, size, packet, 10, 3, [0x90, 36, 127] as [UInt8])
        packet = MIDIPacketListAdd(list, size, packet, 20, 2, [0xC1, 7] as [UInt8])
        packet = MIDIPacketListAdd(list, size, packet, 30, 3, [0xB0, 1, 64] as [UInt8])
        XCTAssertEqual(MIDIManager.packets(in: UnsafePointer(list)), [[0x90, 36, 127], [0xC1, 7], [0xB0, 1, 64]])
    }
}
