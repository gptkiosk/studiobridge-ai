import XCTest
@testable import StudioBridgeCore

final class DeckMathTests: XCTestCase {
    private func stems() -> [StemState] {
        return [StemState(), StemState(volume: 0.5), StemState(volume: 0.8), StemState(volume: 0.7, muted: true)]
    }

    func testKaraokeModesScaleOnlyTheVocal() {
        XCTAssertEqual(DeckMath.gains(stems: stems(), mode: .full), [1, 0.5, 0.8, 0])
        let practice = DeckMath.gains(stems: stems(), mode: .practice)
        XCTAssertEqual(practice[0], 1)
        XCTAssertEqual(practice[2], 0.24, accuracy: 0.0001)
        XCTAssertEqual(DeckMath.gains(stems: stems(), mode: .karaoke), [1, 0.5, 0, 0])
    }

    func testSoloSilencesEverythingElse() {
        var all = stems()
        all[1].solo = true
        XCTAssertEqual(DeckMath.gains(stems: all, mode: .full), [0, 0.5, 0, 0])
        all[1].muted = true   // mute wins over solo
        XCTAssertEqual(DeckMath.gains(stems: all, mode: .full), [0, 0, 0, 0])
    }

    func testClickBarLengthAndAccent() {
        let bar = DeckMath.clickBar(bpm: 120, sampleRate: 44_100)
        XCTAssertEqual(bar.count, 88_200)                       // four beats of half a second
        XCTAssertEqual(DeckMath.barDuration(bpm: 120), 2.0)
        // Each beat starts with a click and is silent before the next one.
        for beat in 0..<4 {
            let start = beat * 22_050
            XCTAssertGreaterThan(bar[start..<start + 200].map { abs($0) }.max() ?? 0, 0.3)
            XCTAssertEqual(bar[start + 20_000], 0)
        }
    }

    func testDecibelsAndClipThreshold() {
        XCTAssertEqual(DeckMath.decibels(1), 0, accuracy: 0.001)
        XCTAssertEqual(DeckMath.decibels(0.5), -6.02, accuracy: 0.01)
        XCTAssertEqual(DeckMath.decibels(0), -60)
        XCTAssertEqual(DeckMath.decibels(DeckMath.clipThreshold), -0.5, accuracy: 0.01)
    }

    func testMeterBarIsEmptyAtTheMixersNoiseFloor() {
        XCTAssertEqual(DeckMath.meterFraction(0.0025), 0)             // about -52 dBFS
        XCTAssertEqual(DeckMath.meterFraction(0), 0)
        XCTAssertEqual(DeckMath.meterFraction(0.0631), 0.6, accuracy: 0.01)   // -24 dBFS
        XCTAssertEqual(DeckMath.meterFraction(0.0056), 0.25, accuracy: 0.01)  // -45 dBFS, just above the gate
        XCTAssertEqual(DeckMath.meterFraction(1), 1)
        XCTAssertEqual(DeckMath.meterFraction(3), 1)
    }

    func testTimeText() {
        XCTAssertEqual(DeckMath.timeText(0), "0:00")
        XCTAssertEqual(DeckMath.timeText(65.9), "1:05")
        XCTAssertEqual(DeckMath.timeText(-3), "0:00")
    }
}

final class DeckLinkTests: XCTestCase {
    /// Regression: the first version linked these with Combine and recursed until it crashed.
    func testModeSwitchAndPad8StayInStepWithoutLooping() {
        let bridge = BridgeController(config: .default, configURL: nil)
        let hub = AudioHub(settings: DeckSettings())
        bridge.link(to: hub)

        hub.setMode(.karaoke)                     // on-screen switch
        XCTAssertTrue(bridge.vocalMuted)
        hub.setMode(.practice)
        XCTAssertFalse(bridge.vocalMuted)

        bridge.tapPad(7)                          // pad 8
        XCTAssertEqual(hub.mode, .karaoke)
        XCTAssertTrue(bridge.vocalMuted)
        bridge.tapPad(7)
        XCTAssertEqual(hub.mode, .practice)       // back to the mode in use before
        XCTAssertFalse(bridge.vocalMuted)

        bridge.handle(.noteOn(channel: 1, note: 19, velocity: 100), from: .pads)   // hardware pad 8
        XCTAssertEqual(hub.mode, .karaoke)
        hub.setMode(.full)
        XCTAssertFalse(bridge.vocalMuted)
    }
}

final class DeckLayerTests: XCTestCase {
    private func tone(_ name: String, in folder: URL) -> URL {
        let url = folder.appendingPathComponent(name)
        try? MusicGenerator.wav(pcm16: Data(repeating: 0, count: 48_000 * 4), sampleRate: 48_000, channels: 2).write(to: url)
        return url
    }

    func testRowsTakeSwitchableInstrumentsAndLoseThemWhenReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hub = AudioHub(settings: DeckSettings())
        hub.load(tone("Rhythm.wav", in: folder), into: 1)
        XCTAssertEqual(hub.duration, 1.0, accuracy: 0.01)

        hub.setLayers([tone("Drums.wav", in: folder), tone("Bass.wav", in: folder), folder.appendingPathComponent("Missing.wav")], slot: 1)
        XCTAssertEqual(hub.layers[1].map { $0.name }, ["Drums", "Bass"])        // the unreadable file is left out
        XCTAssertEqual(hub.layers[0], [])
        hub.setLayerMuted(true, slot: 1, layer: 0)
        XCTAssertEqual(hub.layers[1].map { $0.muted }, [true, false])
        hub.setLayerMuted(true, slot: 1, layer: 9)                               // out of range: ignored
        hub.setLayerMuted(true, slot: 7, layer: 0)

        hub.load(tone("Other song.wav", in: folder), into: 1)                    // a new file replaces the layers
        XCTAssertEqual(hub.layers[1], [])
        hub.setLayers([tone("Drums.wav", in: folder)], slot: 1)
        hub.clear(slot: 1)
        XCTAssertEqual(hub.layers[1], [])
    }
}

final class DeckSettingsTests: XCTestCase {
    func testOutOfRangeValuesAreClamped() throws {
        let json = Data(#"{"bpm": 900, "pitch": -20, "volumes": [2, -1, 0.5, 0.5], "stemPaths": ["a"]}"#.utf8)
        let settings = try JSONDecoder().decode(DeckSettings.self, from: json)
        XCTAssertEqual(settings.bpm, 240)
        XCTAssertEqual(settings.pitch, -6)
        XCTAssertEqual(settings.volumes, [1, 0, 0.5, 0.5])
        XCTAssertEqual(settings.stemPaths, ["", "", ""])
    }

    func testPhase2ConfigGetsDefaultDeck() throws {
        let config = try JSONDecoder().decode(AppConfig.self, from: Data(#"{"padNotes":[12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27]}"#.utf8))
        XCTAssertEqual(config.deck, DeckSettings())
        XCTAssertEqual(config.mixerNameMatches, ["MG-XU", "MG10XU"])
    }

    func testDeviceResolution() {
        let devices = [
            AudioDevice(id: 1, name: "Built-in Output", inputChannels: 0, outputChannels: 2),
            AudioDevice(id: 2, name: "MG-XU", inputChannels: 2, outputChannels: 2),
            AudioDevice(id: 3, name: "Built-in Microphone", inputChannels: 2, outputChannels: 0),
        ]
        let mixer = ["MG-XU", "MG10XU"]
        XCTAssertEqual(AudioDevices.resolve(chosen: "", mixerMatches: mixer, input: false, in: devices)?.id, 2)
        XCTAssertEqual(AudioDevices.resolve(chosen: "", mixerMatches: mixer, input: true, in: devices)?.id, 2)
        XCTAssertEqual(AudioDevices.resolve(chosen: "Built-in Output", mixerMatches: mixer, input: false, in: devices)?.id, 1)
        // A chosen device that is unplugged, or cannot do the job, falls back to the mixer.
        XCTAssertEqual(AudioDevices.resolve(chosen: "Gone", mixerMatches: mixer, input: false, in: devices)?.id, 2)
        XCTAssertEqual(AudioDevices.resolve(chosen: "Built-in Output", mixerMatches: mixer, input: true, in: devices)?.id, 2)
        XCTAssertNil(AudioDevices.resolve(chosen: "", mixerMatches: mixer, input: false, in: [devices[0]]))
    }
}
