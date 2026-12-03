import XCTest
@testable import StudioBridgeCore

final class KeyboardSplitterTests: XCTestCase {
    func testZonesGoToTheirChannels() {
        let splitter = KeyboardSplitter()
        XCTAssertEqual(splitter.process(.noteOn(channel: 1, note: 59, velocity: 90)), [.noteOn(channel: 2, note: 59, velocity: 90)])
        XCTAssertEqual(splitter.process(.noteOn(channel: 1, note: 60, velocity: 80)), [.noteOn(channel: 1, note: 60, velocity: 80)])
        XCTAssertEqual(splitter.process(.noteOff(channel: 1, note: 59, velocity: 0)), [.noteOff(channel: 2, note: 59, velocity: 0)])
        XCTAssertEqual(splitter.process(.noteOff(channel: 1, note: 60, velocity: 0)), [.noteOff(channel: 1, note: 60, velocity: 0)])
    }

    func testOctaveShiftPerZone() {
        var settings = SplitSettings()
        settings.lowerOctave = -1
        settings.upperOctave = 2
        let splitter = KeyboardSplitter(settings: settings)
        XCTAssertEqual(splitter.process(.noteOn(channel: 1, note: 48, velocity: 1)), [.noteOn(channel: 2, note: 36, velocity: 1)])
        XCTAssertEqual(splitter.process(.noteOn(channel: 1, note: 72, velocity: 1)), [.noteOn(channel: 1, note: 96, velocity: 1)])
    }

    func testNoteOffFollowsItsNoteOnAfterSettingsChange() {
        let splitter = KeyboardSplitter()
        _ = splitter.process(.noteOn(channel: 1, note: 50, velocity: 100))   // lower zone, ch 2, note 50

        var changed = SplitSettings()
        changed.splitNote = 40      // key 50 would now be in the upper zone
        changed.upperOctave = 1
        splitter.settings = changed

        XCTAssertEqual(splitter.process(.noteOff(channel: 1, note: 50, velocity: 0)), [.noteOff(channel: 2, note: 50, velocity: 0)])
        XCTAssertEqual(splitter.releaseAll(), [])
    }

    func testNoteHeldWhileSplitIsSwitchedOffStillReleasesCorrectly() {
        let splitter = KeyboardSplitter()
        _ = splitter.process(.noteOn(channel: 1, note: 40, velocity: 100))
        var off = SplitSettings()
        off.enabled = false
        splitter.settings = off
        XCTAssertEqual(splitter.process(.noteOff(channel: 1, note: 40, velocity: 0)), [.noteOff(channel: 2, note: 40, velocity: 0)])
        // With nothing sounding and the split off, messages pass untouched.
        XCTAssertEqual(splitter.process(.noteOn(channel: 1, note: 40, velocity: 5)), [.noteOn(channel: 1, note: 40, velocity: 5)])
    }

    func testRetriggerEndsThePreviousNoteFirst() {
        let splitter = KeyboardSplitter()
        _ = splitter.process(.noteOn(channel: 1, note: 64, velocity: 100))
        XCTAssertEqual(
            splitter.process(.noteOn(channel: 1, note: 64, velocity: 70)),
            [.noteOff(channel: 1, note: 64, velocity: 0), .noteOn(channel: 1, note: 64, velocity: 70)]
        )
    }

    func testNotesShiftedOffTheRangeAreDropped() {
        var settings = SplitSettings()
        settings.upperOctave = 2
        let splitter = KeyboardSplitter(settings: settings)
        XCTAssertEqual(splitter.process(.noteOn(channel: 1, note: 108, velocity: 100)), [])
        XCTAssertEqual(splitter.process(.noteOff(channel: 1, note: 108, velocity: 0)), [])
    }

    func testSustainPedalReachesBothZones() {
        let splitter = KeyboardSplitter()
        XCTAssertEqual(
            splitter.process(.controlChange(channel: 1, controller: 64, value: 127)),
            [.controlChange(channel: 1, controller: 64, value: 127), .controlChange(channel: 2, controller: 64, value: 127)]
        )
    }

    func testReleaseAllEndsEverySoundingNote() {
        let splitter = KeyboardSplitter()
        _ = splitter.process(.noteOn(channel: 1, note: 30, velocity: 100))
        _ = splitter.process(.noteOn(channel: 1, note: 90, velocity: 100))
        let released = splitter.releaseAll()
        XCTAssertEqual(released.count, 2)
        XCTAssertTrue(released.contains(.noteOff(channel: 2, note: 30, velocity: 0)))
        XCTAssertTrue(released.contains(.noteOff(channel: 1, note: 90, velocity: 0)))
        XCTAssertEqual(splitter.releaseAll(), [])
    }

    func testSettingsAreClamped() {
        var settings = SplitSettings()
        settings.lowerOctave = 9
        settings.upperChannel = 0
        settings.lowerChannel = 40
        let splitter = KeyboardSplitter(settings: settings)
        XCTAssertEqual(splitter.settings.lowerOctave, 2)
        XCTAssertEqual(splitter.settings.upperChannel, 1)
        XCTAssertEqual(splitter.settings.lowerChannel, 16)
    }
}

final class MusicalKeyTests: XCTestCase {
    func testCMajorIsTheWhiteKeys() {
        let key = MusicalKey(root: 0, scale: .major)
        XCTAssertEqual((60...71).filter { key.contains(UInt8($0)) }, [60, 62, 64, 65, 67, 69, 71])
    }

    func testAMinorPentatonicAcrossOctaves() {
        let key = MusicalKey(root: 9, scale: .minorPentatonic)   // A C D E G
        for note in [21, 24, 26, 28, 31, 57, 60, 108] { XCTAssertTrue(key.contains(UInt8(note)), "\(note)") }
        for note in [22, 23, 59, 61] { XCTAssertFalse(key.contains(UInt8(note)), "\(note)") }
        XCTAssertEqual(key.title, "A Minor pentatonic")
    }

    func testRootIsNormalised() {
        XCTAssertEqual(MusicalKey(root: 14, scale: .major).root, 2)
        XCTAssertEqual(MusicalKey(root: -1, scale: .major).root, 11)
    }
}

final class PadMapperTests: XCTestCase {
    func testHardwareNotesBecomeFixedNotesForLive() {
        let mapper = PadMapper()
        // Pad 1 (hardware note 12) is Play / Stop.
        XCTAssertEqual(mapper.process(.noteOn(channel: 1, note: 12, velocity: 35)), [.noteOn(channel: 16, note: 36, velocity: 127)])
        XCTAssertEqual(mapper.process(.noteOff(channel: 1, note: 12, velocity: 0)), [.noteOff(channel: 16, note: 36, velocity: 0)])
        // Pad 16 is the last scene.
        XCTAssertEqual(mapper.process(.noteOn(channel: 1, note: 27, velocity: 1)), [.noteOn(channel: 16, note: 51, velocity: 127)])
    }

    func testAftertouchAndUnknownNotesAreDropped() {
        let mapper = PadMapper()
        XCTAssertEqual(mapper.process(.polyPressure(channel: 1, note: 12, pressure: 50)), [])
        XCTAssertEqual(mapper.process(.channelPressure(channel: 1, pressure: 50)), [])
        XCTAssertEqual(mapper.process(.noteOn(channel: 1, note: 99, velocity: 100)), [])
    }

    func testLocalActionsAreNotSentToLive() {
        let mapper = PadMapper()
        XCTAssertEqual(PadAction.defaultLayout[7], .karaokeMute)   // pad 8
        XCTAssertEqual(mapper.process(.noteOn(channel: 1, note: 19, velocity: 100)), [])
        XCTAssertEqual(mapper.process(.noteOn(channel: 1, note: 15, velocity: 100)), [])   // pad 4, lyrics scroll
    }

    func testEncoderControllersPassOnTheControlChannel() {
        XCTAssertEqual(
            PadMapper().process(.controlChange(channel: 1, controller: 7, value: 65)),
            [.controlChange(channel: 16, controller: 7, value: 65)]
        )
    }

    func testSilentWhileLearning() {
        let mapper = PadMapper()
        mapper.setSilent(true)
        XCTAssertEqual(mapper.process(.noteOn(channel: 1, note: 12, velocity: 100)), [])
        mapper.setSilent(false)
        XCTAssertEqual(mapper.process(.noteOn(channel: 1, note: 12, velocity: 100)).count, 1)
    }
}

final class BridgeControllerTests: XCTestCase {
    private func makeBridge() -> BridgeController {
        return BridgeController(config: .default, configURL: nil)
    }

    func testHeldKeysFollowThePiano() {
        let bridge = makeBridge()
        bridge.handle(.noteOn(channel: 1, note: 60, velocity: 100), from: .piano)
        bridge.handle(.noteOn(channel: 1, note: 64, velocity: 100), from: .piano)
        bridge.handle(.noteOff(channel: 1, note: 60, velocity: 0), from: .piano)
        XCTAssertEqual(bridge.heldKeys, [64])
    }

    func testPad8TogglesVocalMute() {
        let bridge = makeBridge()
        XCTAssertFalse(bridge.vocalMuted)
        bridge.handle(.noteOn(channel: 1, note: 19, velocity: 100), from: .pads)
        XCTAssertTrue(bridge.vocalMuted)
        XCTAssertEqual(bridge.pressedPads, [7])
        bridge.handle(.noteOff(channel: 1, note: 19, velocity: 0), from: .pads)
        XCTAssertTrue(bridge.vocalMuted)
        XCTAssertEqual(bridge.pressedPads, [])
        bridge.tapPad(7)
        XCTAssertFalse(bridge.vocalMuted)
    }

    func testArmingIsExclusiveAndTogglesOff() {
        let bridge = makeBridge()
        bridge.tapPad(4)
        XCTAssertEqual(bridge.armed, .armMic1)
        bridge.tapPad(5)
        XCTAssertEqual(bridge.armed, .armMic2)
        bridge.tapPad(5)
        XCTAssertNil(bridge.armed)
    }

    func testLearningRecordsSixteenDistinctPads() {
        let bridge = makeBridge()
        bridge.startLearning()
        XCTAssertEqual(bridge.learningPad, 0)

        bridge.handle(.noteOn(channel: 1, note: 70, velocity: 100), from: .pads)
        XCTAssertEqual(bridge.learningPad, 1)
        bridge.handle(.noteOn(channel: 1, note: 70, velocity: 100), from: .pads)   // same pad again: ignored
        XCTAssertEqual(bridge.learningPad, 1)
        XCTAssertFalse(bridge.vocalMuted)

        for note in 71..<86 {
            bridge.handle(.noteOn(channel: 1, note: UInt8(note), velocity: 100), from: .pads)
        }
        XCTAssertNil(bridge.learningPad)
        XCTAssertEqual(bridge.config.padNotes, Array(70..<86))

        // The new layout is live: note 77 is now pad 8.
        bridge.handle(.noteOn(channel: 1, note: 77, velocity: 100), from: .pads)
        XCTAssertTrue(bridge.vocalMuted)
    }

    func testCancelLearningKeepsTheOldLayout() {
        let bridge = makeBridge()
        bridge.startLearning()
        bridge.handle(.noteOn(channel: 1, note: 70, velocity: 100), from: .pads)
        bridge.cancelLearning()
        XCTAssertNil(bridge.learningPad)
        XCTAssertEqual(bridge.config.padNotes, PadMapper.defaultNotes)
    }

    func testSettingsChangesAreSaved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("config.json")
        let bridge = BridgeController(config: .default, configURL: url)

        var split = SplitSettings()
        split.splitNote = 55
        bridge.setSplit(split)
        bridge.setKey(MusicalKey(root: 9, scale: .minor))

        let reloaded = AppConfig.load(from: url)
        XCTAssertEqual(reloaded.split.splitNote, 55)
        XCTAssertEqual(reloaded.key, MusicalKey(root: 9, scale: .minor))
    }
}

final class ConfigCompatibilityTests: XCTestCase {
    func testPhase1ConfigStillLoads() throws {
        let json = Data(#"{"controlPortName":"StudioBridge Control","keysPortName":"StudioBridge Keys","padsNameMatches":["Maschine Mikro"],"pianoNameMatches":["Digital Piano"]}"#.utf8)
        let config = try JSONDecoder().decode(AppConfig.self, from: json)
        XCTAssertEqual(config.split, SplitSettings())
        XCTAssertEqual(config.padNotes, PadMapper.defaultNotes)
        XCTAssertEqual(config.padActions, PadAction.defaultLayout)
    }

    func testWrongLengthPadListsFallBack() throws {
        let json = Data(#"{"padNotes":[1,2,3],"padActions":["playStop"]}"#.utf8)
        let config = try JSONDecoder().decode(AppConfig.self, from: json)
        XCTAssertEqual(config.padNotes, PadMapper.defaultNotes)
        XCTAssertEqual(config.padActions, PadAction.defaultLayout)
    }
}
