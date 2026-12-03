import AVFoundation
import XCTest
@testable import StudioBridgeCore

final class RecordingTests: XCTestCase {
    private var song: URL!

    override func setUpWithError() throws {
        song = FileManager.default.temporaryDirectory.appendingPathComponent("sb-recording-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: TakeStore.folder(in: song), withIntermediateDirectories: true, attributes: nil)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: song)
    }

    /// A steady tone, as a mono WAV.
    @discardableResult
    private func tone(_ name: String, seconds: Double, level: Float = 0.5, rate: Double = 44_100, pitch: Double = 440, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? TakeStore.folder(in: song)).appendingPathComponent(name)
        let samples = (0..<Int(seconds * rate)).map { Float(sin(Double($0) * 2 * .pi * pitch / rate)) * level }
        try AudioData.writeStereo(samples, rate: rate, to: url)
        return url
    }

    private func loudness(_ samples: [Float], from: Double, to: Double, rate: Double) -> Float {
        let slice = samples[min(Int(from * rate), samples.count)..<min(Int(to * rate), samples.count)]
        guard !slice.isEmpty else { return 0 }
        return (slice.reduce(Float(0)) { $0 + $1 * $1 } / Float(slice.count)).squareRoot()
    }

    // MARK: Arithmetic

    func testFileStartAllowsForCountInAndDelays() {
        // Recording began half a second before the song did, on devices adding 20 ms.
        XCTAssertEqual(TakeMath.fileStart(startPosition: 0, elapsed: -0.5, latency: 0.02), -0.52, accuracy: 1e-9)
        XCTAssertEqual(TakeMath.fileStart(startPosition: 30, elapsed: 0.1, latency: 0), 30.1, accuracy: 1e-9)
    }

    func testRunUpIsACountInAtTheStartAndABarElsewhere() {
        XCTAssertEqual(TakeMath.preRoll(punch: 0, bar: 2).position, 0)
        XCTAssertTrue(TakeMath.preRoll(punch: 0, bar: 2).countIn)
        XCTAssertEqual(TakeMath.preRoll(punch: 10, bar: 2).position, 8)
        XCTAssertFalse(TakeMath.preRoll(punch: 10, bar: 2).countIn)
        XCTAssertEqual(TakeMath.preRoll(punch: 1, bar: 2).position, 0)
    }

    func testALaterTakeReplacesAnEarlierOneWhereTheyOverlap() {
        let first = TakeMath.Piece(start: 0, samples: [Float](repeating: 1, count: 100))
        let second = TakeMath.Piece(start: 40, samples: [Float](repeating: -1, count: 20))
        let joined = TakeMath.assemble([first, second], fade: 4)
        XCTAssertEqual(joined.count, 100)
        XCTAssertEqual(joined[10], 1)
        XCTAssertEqual(joined[50], -1)                 // the middle of the newer take
        XCTAssertEqual(joined[80], 1)
        XCTAssertGreaterThan(joined[40], -1)           // faded in, not switched
        XCTAssertLessThan(joined[40], 1)
    }

    func testOnlyTheStretchAfterRecordWasPressedIsUsed() throws {
        let rate = 100.0
        let samples = (0..<1000).map { Float($0) }      // ten seconds; file began at 3 s into the song
        let take = Take(id: 1, file: "x", fileStart: 3, start: 5, end: 9)
        let piece = try XCTUnwrap(TakeMath.piece(for: take, samples: samples, rate: rate, nudge: 0))
        XCTAssertEqual(piece.start, 500)
        XCTAssertEqual(piece.samples.first, 200)
        XCTAssertEqual(piece.samples.count, 400)
        let nudged = try XCTUnwrap(TakeMath.piece(for: take, samples: samples, rate: rate, nudge: -0.1))
        XCTAssertEqual(nudged.start, 490)
        XCTAssertNil(TakeMath.piece(for: Take(id: 2, file: "x", fileStart: 0, start: 20, end: 30), samples: samples, rate: rate, nudge: 0))
    }

    func testQuietRecordingsAreBroughtUpButSilenceIsLeftAlone() {
        XCTAssertEqual(TakeMath.normalisingGain(peak: 0.1), 7.08, accuracy: 0.01)
        XCTAssertEqual(TakeMath.normalisingGain(peak: 0), 1)
        XCTAssertEqual(TakeMath.normalisingGain(peak: 0.001), 30)
    }

    func testResamplingKeepsTheLength() {
        let samples = (0..<480).map { Float($0) }
        let converted = TakeMath.resample(samples, from: 48_000, to: 44_100)
        XCTAssertEqual(converted.count, 441)
        XCTAssertEqual(converted.last ?? 0, 479, accuracy: 1.5)
    }

    // MARK: Saved state

    func testRecordingsSurviveSavingAndOldFilesGetDefaults() throws {
        var recording = SongRecording()
        recording.parts.append(Part(id: recording.takeID(), name: "Guitar", isVocal: false))
        recording.parts[0].takes.append(Take(id: recording.takeID(), file: "a.wav", fileStart: -0.5, start: 0, end: 12))
        recording.polish = VocalPolish(preset: .bright, reverb: 0.6)
        recording.nudgeMs = -15
        try TakeStore.save(recording, song: song)
        XCTAssertEqual(TakeStore.load(song: song), recording)

        try Data(#"{"parts":[{"id":7,"name":"My vocal","isVocal":true,"isDrums":false,"level":1,"muted":false,"takes":[]}]}"#.utf8)
            .write(to: TakeStore.folder(in: song).appendingPathComponent("takes.json"))
        let old = TakeStore.load(song: song)
        XCTAssertEqual(old.nextID, 8)                  // never reuses an id
        XCTAssertEqual(old.polish, VocalPolish())
        XCTAssertEqual(old.drumSnap, 4)
    }

    func testPartNamesAndFileNamesNeverCollide() throws {
        var recording = SongRecording()
        XCTAssertEqual(recording.freeName("Guitar"), "Guitar")
        recording.parts.append(Part(id: 5, name: "Guitar", isVocal: false))
        XCTAssertEqual(recording.freeName("guitar"), "guitar 2")
        let folder = TakeStore.folder(in: song)
        XCTAssertEqual(TakeStore.freeFile(named: "Song", ext: "wav", in: folder).lastPathComponent, "Song.wav")
        try Data().write(to: folder.appendingPathComponent("Song.wav"))
        XCTAssertEqual(TakeStore.freeFile(named: "Song", ext: "wav", in: folder).lastPathComponent, "Song 2.wav")
    }

    // MARK: Joining takes

    func testTakesAreJoinedIntoOneFileLinedUpWithTheSong() throws {
        try tone("one.wav", seconds: 4, level: 0.1)
        let part = Part(id: 0, name: "My vocal", isVocal: true, takes: [
            Take(id: 1, file: "one.wav", fileStart: 1, start: 2, end: 5),
            Take(id: 2, file: "missing.wav", fileStart: 0, start: 0, end: 1),
            Take(id: 3, file: "one.wav", fileStart: 0, start: 0, end: 1, included: false),
        ])
        let url = try XCTUnwrap(try PartRenderer.render(part, song: song, nudgeMs: 0))
        XCTAssertEqual(url.lastPathComponent, "My vocal.wav")
        let audio = try AudioData.readMono(url)
        XCTAssertEqual(Double(audio.samples.count) / audio.rate, 5, accuracy: 0.01)
        XCTAssertEqual(loudness(audio.samples, from: 0.2, to: 1.8, rate: audio.rate), 0, accuracy: 0.001)
        XCTAssertGreaterThan(loudness(audio.samples, from: 2.5, to: 4.5, rate: audio.rate), 0.3)   // brought up from 0.1
        XCTAssertNil(try PartRenderer.render(Part(id: 9, name: "Empty", isVocal: false), song: song, nudgeMs: 0))
    }

    // MARK: Drums

    func testDrumHitsSnapToTheBeatAndLaterPassesReplaceEarlierOnes() {
        let hits = [DrumHit(time: 0.26, pad: 0, velocity: 100), DrumHit(time: 0.49, pad: 1, velocity: 90)]
        let snapped = DrumKit.snap(hits, bpm: 120, division: 2)          // steps of 0.25 s
        XCTAssertEqual(snapped.map { $0.time }, [0.25, 0.5])
        XCTAssertEqual(DrumKit.snap(hits, bpm: 120, division: 0), hits)

        let joined = DrumKit.join([
            (0, 10, [DrumHit(time: 1, pad: 0, velocity: 1), DrumHit(time: 5, pad: 0, velocity: 1), DrumHit(time: 9, pad: 0, velocity: 1)]),
            (4, 6, [DrumHit(time: 4.5, pad: 1, velocity: 1)]),
        ])
        XCTAssertEqual(joined.map { $0.time }, [1, 4.5, 9])
    }

    func testDrumHitsBecomeSound() throws {
        try XCTSkipUnless(DrumKit.isAvailable, "This machine has no built-in drum sounds.")
        let url = song.appendingPathComponent("drums.wav")
        try DrumKit.render([DrumHit(time: 1, pad: 0, velocity: 120), DrumHit(time: 1.5, pad: 1, velocity: 120)], to: url)
        let audio = try AudioData.readMono(url)
        XCTAssertEqual(Double(audio.samples.count) / audio.rate, 4.5, accuracy: 0.05)
        XCTAssertEqual(loudness(audio.samples, from: 0, to: 0.9, rate: audio.rate), 0, accuracy: 0.0005)
        XCTAssertGreaterThan(loudness(audio.samples, from: 1, to: 1.4, rate: audio.rate), 0.005)
        XCTAssertThrowsError(try DrumKit.render([], to: url))
    }

    // MARK: Export

    func testExportMixesStemsAndPartsAndLeavesOutSilencedOnes() throws {
        let folder = TakeStore.folder(in: song)
        var plan = MixPlan()
        plan.stems = [MixPlan.Source(url: try tone("backing.wav", seconds: 2), gain: 0.5),
                      MixPlan.Source(url: try tone("off.wav", seconds: 6), gain: 0)]
        // A different note from the backing, so the two add up instead of cancelling.
        plan.parts = [MixPlan.Source(url: try tone("vocal.wav", seconds: 3, pitch: 660), gain: 0.5, polished: true)]
        plan.polish = VocalPolish(preset: .natural, reverb: 0)
        let output = folder.appendingPathComponent("out.wav")
        var reports: [Double] = []
        try Mixdown.render(plan, to: output, format: .wav) { reports.append($0) }
        let audio = try AudioData.readMono(output)
        XCTAssertEqual(audio.rate, 44_100)
        XCTAssertEqual(Double(audio.samples.count) / audio.rate, 3, accuracy: 0.05)      // the silenced 6 s file does not count
        XCTAssertGreaterThan(loudness(audio.samples, from: 0.5, to: 1.5, rate: audio.rate), loudness(audio.samples, from: 2.3, to: 2.9, rate: audio.rate))
        XCTAssertGreaterThan(loudness(audio.samples, from: 2.3, to: 2.9, rate: audio.rate), 0.02)
        XCTAssertEqual(reports.last, 1)
    }

    func testExportHandlesAKeyShiftRoomSoundAndTheSmallFormat() throws {
        var plan = MixPlan()
        plan.stems = [MixPlan.Source(url: try tone("backing.wav", seconds: 2), gain: 0.6)]
        // A one-channel vocal, as an imported file may be.
        let vocal = song.appendingPathComponent("mono.wav")
        try MusicGenerator.wav(pcm16: Data((0..<44_100 * 2).flatMap { index -> [UInt8] in
            let value = Int16(sin(Double(index) * 0.06) * 9_000)
            return [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
        }), sampleRate: 44_100, channels: 1).write(to: vocal)
        plan.parts = [MixPlan.Source(url: vocal, gain: 0.6, polished: true)]
        plan.pitch = 2
        plan.polish = VocalPolish(preset: .warm, reverb: 0.5)
        let output = song.appendingPathComponent("out.m4a")
        try Mixdown.render(plan, to: output, format: .m4a)
        let file = try AVAudioFile(forReading: output)
        let seconds = Double(file.length) / file.processingFormat.sampleRate
        XCTAssertGreaterThan(seconds, 4)               // two seconds of music and a tail for the room sound
        XCTAssertLessThan(seconds, 5.5)
    }

    func testExportRefusesAnEmptyMix() throws {
        var plan = MixPlan()
        plan.stems = [MixPlan.Source(url: try tone("backing.wav", seconds: 1), gain: 0)]
        XCTAssertTrue(plan.isEmpty)
        XCTAssertThrowsError(try Mixdown.render(plan, to: song.appendingPathComponent("out.wav"), format: .wav))
    }

    // MARK: The session

    private func wait(_ seconds: Double = 5, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testSessionLoadsASongsPartsIntoTheDeckAndExportsThem() throws {
        try tone("My vocal take.wav", seconds: 3)
        var saved = SongRecording()
        saved.parts[0].takes = [Take(id: 1, file: "My vocal take.wav", fileStart: 0, start: 0.5, end: 3)]
        saved.parts.append(Part(id: 2, name: "Guitar", isVocal: false, level: 0.4, muted: true))
        saved.nextID = 3
        try TakeStore.save(saved, song: song)

        let hub = AudioHub(settings: DeckSettings())
        let session = RecordingSession(hub: hub)
        session.setFolder(song)
        wait { !hub.extras.isEmpty }
        XCTAssertEqual(hub.extras.map { $0.name }, ["My vocal"])          // the guitar has nothing to play yet
        XCTAssertTrue(hub.extras[0].polished)
        XCTAssertEqual(hub.duration, 3, accuracy: 0.05)

        // Bringing in a file gives the guitar its sound; it is copied, not moved.
        let outside = try tone("riff.wav", seconds: 4, in: song)
        session.importAudio(outside, into: 2)
        wait { hub.extras.count == 2 }
        XCTAssertEqual(hub.extras.map { $0.name }, ["My vocal", "Guitar"])
        XCTAssertTrue(hub.extras[1].muted)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertEqual(TakeStore.load(song: song).parts[1].imported, "Guitar (imported).wav")

        session.setLevel(0.3, part: 0)
        XCTAssertEqual(hub.mixPlan().parts.map { $0.gain }, [0.3, 0])

        session.export(title: "My: Song")
        wait(15) { !session.isExporting }
        let exported = try XCTUnwrap(session.lastExport)
        XCTAssertEqual(exported.lastPathComponent, "My Song.wav")
        XCTAssertEqual(exported.deletingLastPathComponent().lastPathComponent, "Finished")
        XCTAssertGreaterThan(try AVAudioFile(forReading: exported).length, 44_100 * 3)

        // Unticking the only take leaves the vocal with nothing to play.
        session.setIncluded(false, take: 1)
        wait { hub.extras.count == 1 }
        XCTAssertEqual(hub.extras.map { $0.name }, ["Guitar"])
    }

    func testAddingAndRemovingParts() {
        let hub = AudioHub(settings: DeckSettings())
        let session = RecordingSession(hub: hub)
        session.setFolder(song)
        let guitar = session.addPart(named: "Guitar")
        let second = session.addPart(named: "Guitar")
        let drums = session.addPart(named: "Drums", drums: true)
        XCTAssertEqual(session.recording.parts.map { $0.name }, ["My vocal", "Guitar", "Guitar 2", "Drums"])
        XCTAssertEqual(session.armed, drums)
        XCTAssertTrue(session.armedPart?.isDrums == true)
        session.removePart(drums)
        session.removePart(0)                           // the vocal part always stays
        XCTAssertEqual(session.recording.parts.map { $0.id }, [0, guitar, second])
        XCTAssertEqual(session.armed, 0)
        XCTAssertEqual(TakeStore.load(song: song).parts.count, 3)
    }

    func testPadsPlayDrumsOnlyInDrumMode() {
        let bridge = BridgeController(config: .default, configURL: nil)
        var hits: [Int] = []
        bridge.onDrumHit = { pad, _ in hits.append(pad) }
        bridge.handle(.noteOn(channel: 1, note: 12, velocity: 100), from: .pads)
        XCTAssertEqual(hits, [])
        bridge.setDrumMode(true)
        bridge.handle(.noteOn(channel: 1, note: 13, velocity: 100), from: .pads)
        bridge.tapPad(7)                                // pad 8 is the vocal mute in normal use
        XCTAssertEqual(hits, [1, 7])
        XCTAssertFalse(bridge.vocalMuted)
    }

    /// Uses the real audio output, so it only runs when asked: STUDIOBRIDGE_LIVE=1 swift test
    func testLivePlaybackOfPartsAndDrums() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STUDIOBRIDGE_LIVE"] == "1", "Needs a real audio device.")
        let hub = AudioHub(settings: DeckSettings())
        hub.load(try tone("backing.wav", seconds: 3, level: 0.05), into: 0)
        // A one-channel file through the vocal polish is the awkward case.
        let mono = TakeStore.folder(in: song).appendingPathComponent("mono.wav")
        try MusicGenerator.wav(pcm16: Data(count: 44_100 * 2 * 3), sampleRate: 44_100, channels: 1).write(to: mono)
        hub.setExtras([ExtraTrack(id: 1, name: "Vocal", url: mono, volume: 0.5, muted: false, polished: true)])
        hub.play()
        XCTAssertTrue(hub.isPlaying, hub.message ?? "")
        wait(0.4) { false }
        hub.setPitch(2)
        hub.setExtras([ExtraTrack(id: 1, name: "Vocal", url: mono, volume: 0.5, muted: false, polished: true),
                       ExtraTrack(id: 2, name: "Guitar", url: try tone("g.wav", seconds: 2, level: 0.05), volume: 0.5, muted: false, polished: false)])
        XCTAssertTrue(hub.isPlaying)
        hub.setPolish(VocalPolish(preset: .bright, reverb: 0.8))
        hub.pause()

        var kept: RecordedTake?
        hub.onRecordingFinished = { kept = $0 }
        hub.seek(to: 0)
        hub.startDrumRecording()
        XCTAssertTrue(hub.isRecording, hub.message ?? "")
        XCTAssertTrue(hub.clock.countingIn)
        wait(3.2) { false }                              // past the count-in bar at 100 BPM
        hub.hitDrum(pad: 0, velocity: 60)
        wait(0.3) { false }
        hub.hitDrum(pad: 1, velocity: 60)
        wait(0.2) { false }
        hub.stopRecording()
        XCTAssertFalse(hub.isRecording)
        let take = try XCTUnwrap(kept)
        XCTAssertEqual(take.hits.map { $0.pad }, [0, 1])
        XCTAssertEqual(take.start, 0)
        XCTAssertEqual(take.hits[1].time - take.hits[0].time, 0.3, accuracy: 0.08)
        XCTAssertNil(hub.message)
        hub.shutDown()
    }
}
