import AppKit
import StudioBridgeCore
import SwiftUI

/// `StudioBridgeAI --screenshots <folder>` renders every tab with made-up example content into
/// PNG files and exits. It is how the pictures in the documentation are produced, and it runs in
/// CI as a check that every screen still lays out without crashing.
///
/// Nothing real is touched: no config file, no Keychain, no MIDI or audio device, no network.
enum ScreenshotMode {
    static func folder(from arguments: [String]) -> URL? {
        guard let flag = arguments.firstIndex(of: "--screenshots"), arguments.indices.contains(flag + 1) else { return nil }
        return URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
    }

    static func run(into folder: URL) -> Never {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        application.appearance = NSAppearance(named: .darkAqua)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("studiobridge-screenshots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
            let scene = try makeScene(in: work)
            let tabs: [(ConsoleView.ConsoleTab, String)] = [(.song, "create"), (.learn, "learn-drums"), (.learn, "learn-piano"), (.lyrics, "practice"), (.record, "record"), (.deck, "mix"), (.hardware, "hardware")]
            for (tab, name) in tabs {
                let size = NSSize(width: 980, height: 720)
                let view = ConsoleView(bridge: scene.bridge, hub: scene.hub, session: scene.session, prompter: scene.prompter,
                                       chords: scene.chords, splitter: scene.splitter, recording: scene.recording, coach: scene.coach,
                                       stemLibrary: scene.stemLibrary, initialTab: tab, learnPiano: name == "learn-piano")
                    .frame(width: size.width, height: size.height)
                let host = NSHostingView(rootView: view)
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView],
                                      backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                RunLoop.main.run(until: Date().addingTimeInterval(0.8))
                host.layoutSubtreeIfNeeded()
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    throw ServiceError("The \(name) screen could not be rendered.")
                }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]), png.count > 20_000 else {
                    throw ServiceError("The \(name) screen rendered empty.")
                }
                try png.write(to: folder.appendingPathComponent(name + ".png"))
                print("wrote \(name).png (\(bitmap.pixelsWide) x \(bitmap.pixelsHigh))")
            }

            // Also render the Voice-to-Stem and Stem Browser modal sheets so docs showcase them directly.
            try renderSheet(
                VoiceToStemSheet(
                    voice: scene.voiceToStem,
                    hub: scene.hub,
                    songName: "Paper Lanterns",
                    songKey: MusicalKey(root: 9, scale: .minor),
                    isPresented: .constant(true)
                ),
                size: NSSize(width: 720, height: 640),
                name: "voice-to-stem",
                into: folder
            )
            try renderSheet(
                StemBrowserSheet(
                    library: scene.stemLibrary,
                    hub: scene.hub,
                    projectFolder: scene.session.projectFolder,
                    onOpenSettings: {},
                    isPresented: .constant(true)
                ),
                size: NSSize(width: 720, height: 560),
                name: "stem-browser",
                into: folder
            )
        } catch {
            FileHandle.standardError.write(Data("Screenshots failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        exit(0)
    }

    private static func renderSheet<V: View>(_ content: V, size: NSSize, name: String, into folder: URL) throws {
        let view = content
            .frame(width: size.width, height: size.height)
            .buttonStyle(SoftButtonStyle())
            .accentColor(Theme.accent)
            .foregroundColor(Theme.ink)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw ServiceError("The \(name) sheet could not be rendered.")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]), png.count > 10_000 else {
            throw ServiceError("The \(name) sheet rendered empty.")
        }
        try png.write(to: folder.appendingPathComponent(name + ".png"))
        print("wrote \(name).png (\(bitmap.pixelsWide) x \(bitmap.pixelsHigh))")
    }

    private struct Scene {
        let bridge: BridgeController
        let hub: AudioHub
        let session: SongSession
        let prompter: Teleprompter
        let chords: ChordPlayer
        let splitter: SplitterSession
        let recording: RecordingSession
        let coach: CoachSession
        let stemLibrary: StemLibrarySession
        let voiceToStem: VoiceToStemSession
        let keep: Any
    }

    /// An invented song with its files, loaded the way a real one would be.
    private static func makeScene(in work: URL) throws -> Scene {
        let projects = work.appendingPathComponent("Projects")
        var song = VibeBlueprint(
            title: "Paper Lanterns", bpm: 94, key: MusicalKey(root: 9, scale: .minor),
            groove: "Laid-back swing with a warm electric piano, deep sub-bass and a crisp rimshot on two and four.",
            chords: [.init(symbol: "Am7", notes: [57, 60, 64, 67], beats: 4), .init(symbol: "Fmaj7", notes: [53, 57, 60, 64], beats: 4),
                     .init(symbol: "Dm7", notes: [50, 53, 57, 60], beats: 2), .init(symbol: "E7", notes: [52, 56, 59, 62], beats: 2)],
            sections: [
                .init(name: "Verse 1", lines: ["Amber streetlight on a wet windscreen", "Your coat still warm on the passenger seat", "Radio static, a half-remembered tune"]),
                .init(name: "Chorus", lines: ["Paper lanterns, hold the night", "Paper lanterns, burning slow", "Every breath a little light"]),
            ],
            musicPrompt: "94 BPM laid-back neo-soul groove in A minor, warm electric piano chords, deep sub-bass, crisp rimshot snare, soft shaker."
        )
        song.styleNotes = "Hushed, late-night verses built from small physical details; a wide, repeated hook in the chorus; loose internal rhyme."
        let folder = try ProjectStore.save(song, lyrics: song.lyricsText, root: projects)
        try ProjectStore.saveGuide(SingingGuide(
            overall: "Sing the verses soft and close to the mic, then open up in the chorus. Breathe at the end of every line.",
            lines: [
                .init(text: "Amber streetlight on a wet windscreen", cue: "soft and breathy", notes: [57, 57, 60, 62, 60, 59, 57]),
                .init(text: "Paper lanterns, hold the night", cue: "louder, hold 'night'", notes: [64, 64, 62, 60, 62, 64, 65]),
                .init(text: "Paper lanterns, burning slow", cue: "let 'slow' ring out", notes: [64, 62, 60, 62, 64, 67]),
            ]
        ), in: folder)

        // Forty seconds of silence stands in for each audio file.
        let parts = folder.appendingPathComponent("Full song parts")
        let instruments = parts.appendingPathComponent("Instruments")
        try FileManager.default.createDirectory(at: instruments, withIntermediateDirectories: true, attributes: nil)
        let silence = MusicGenerator.wav(pcm16: Data(count: 8_000 * 2 * 40), sampleRate: 8_000, channels: 1)
        func file(_ name: String, in directory: URL) throws -> URL {
            let url = directory.appendingPathComponent(name + ".wav")
            try silence.write(to: url)
            return url
        }

        var songSettings = SongSettings()
        songSettings.lastProject = folder.path
        let secrets = MemorySecretStore()
        secrets.save("example", for: KeychainStore.openRouterAccount)
        secrets.save("example", for: StemSplitter.secretAccount)
        var splitterSettings = SplitterSettings()
        splitterSettings.address = "http://my-mac.local:8765"
        splitterSettings.everyInstrument = true

        let bridge = BridgeController(config: .default, configURL: nil)
        let hub = AudioHub(settings: DeckSettings())
        let session = SongSession(settings: songSettings, secrets: secrets, root: projects)
        let prompter = Teleprompter(beatsPerLine: 8)
        let chords = ChordPlayer(midi: bridge.midi)
        let splitter = SplitterSession(settings: splitterSettings, secrets: secrets, root: projects)
        bridge.link(to: hub)
        bridge.link(session: session, teleprompter: prompter, hub: hub)
        bridge.link(splitter: splitter, hub: hub, teleprompter: prompter)
        let lyricsLink = session.$lyrics.sink { prompter.setText($0) }
        session.restore()
        session.query = "Redbone Childish Gambino"
        session.theme = "driving home after a night shift"

        hub.load(try file("Backing", in: parts), into: 0)
        hub.load(try file("Rhythm", in: parts), into: 1)
        hub.load(try file("Vocals", in: parts), into: 2)
        hub.setLayers(try ["Other", "Guitar", "Piano"].map { try file($0, in: instruments) }, slot: 0)
        hub.setLayers(try ["Drums", "Bass"].map { try file($0, in: instruments) }, slot: 1)
        hub.setLayerMuted(true, slot: 0, layer: 1)
        hub.setMode(.practice)
        hub.seek(to: 14)
        prompter.setTimings([2, 6, 10, 13, 18, 23])
        prompter.follow(position: 14)
        bridge.handle(.noteOn(channel: 1, note: 60, velocity: 90), from: .piano)
        bridge.handle(.noteOn(channel: 1, note: 64, velocity: 90), from: .piano)
        bridge.handle(.noteOn(channel: 1, note: 27, velocity: 100), from: .pads)

        // A vocal with two takes, a guitar part and a drum part, as a real session would leave them.
        let takes = TakeStore.folder(in: folder)
        try FileManager.default.createDirectory(at: takes, withIntermediateDirectories: true, attributes: nil)
        let tone = MusicGenerator.wav(pcm16: Data((0..<8_000 * 20).flatMap { index -> [UInt8] in
            let value = Int16(sin(Double(index) * 0.2) * 6_000)
            return [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
        }), sampleRate: 8_000, channels: 1)
        for name in ["My vocal take.wav", "My vocal take 2.wav", "Guitar take.wav"] { try tone.write(to: takes.appendingPathComponent(name)) }
        try JSONEncoder().encode([DrumHit(time: 1, pad: 0, velocity: 100), DrumHit(time: 1.5, pad: 1, velocity: 90)])
            .write(to: takes.appendingPathComponent("Drums take.json"))
        var example = SongRecording()
        example.parts = [
            Part(id: 0, name: "My vocal", isVocal: true, takes: [
                Take(id: 3, file: "My vocal take.wav", fileStart: 0, start: 2, end: 20),
                Take(id: 4, file: "My vocal take 2.wav", fileStart: 9, start: 11, end: 19),
            ]),
            Part(id: 1, name: "Guitar", isVocal: false, level: 0.6, takes: [Take(id: 5, file: "Guitar take.wav", fileStart: 4, start: 6, end: 22)]),
            Part(id: 2, name: "Drums", isVocal: false, isDrums: true, takes: [Take(id: 6, file: "Drums take.json", fileStart: 0, start: 0, end: 30)]),
        ]
        example.nextID = 7
        try TakeStore.save(example, song: folder)
        let recording = RecordingSession(hub: hub)
        recording.setFolder(folder)
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))     // the takes are joined off the main thread
        hub.seek(to: 14)

        // A lesson as the AI would return it, stopped part-way through a bar.
        try Coach.save(Lesson(
            drums: try Coach.parseDrums(#"""
            {"kit":"808","why":"Soft, deep 808 sounds sit under the electric piano without crowding the vocal.",
             "patterns":[{"name":"Start here","tip":"Kick on one and three, snare on two and four. Count out loud.","lanes":[{"pad":1,"steps":[1,9]},{"pad":2,"steps":[5,13]}]},
                         {"name":"Main groove","tip":"Keep the hats light and even; let the rim answer the kick.","lanes":[{"pad":1,"steps":[1,8,11]},{"pad":10,"steps":[5,13]},{"pad":3,"steps":[1,3,5,7,9,11,13,15]},{"pad":14,"steps":[4,12]}]},
                         {"name":"Chorus","tip":"Open the hat on the last step to lift into the next bar.","lanes":[{"pad":1,"steps":[1,7,9,11]},{"pad":2,"steps":[5,13]},{"pad":3,"steps":[1,3,5,7,9,11,13]},{"pad":4,"steps":[15]},{"pad":9,"steps":[5,13]}]},
                         {"name":"Fill","tip":"Walk down the toms and land on the crash.","lanes":[{"pad":2,"steps":[9,10]},{"pad":7,"steps":[11,12]},{"pad":6,"steps":[13,14]},{"pad":5,"steps":[15,16]}]}],
             "practice":["Tap the kick and snare of Start here at half speed until it feels automatic.","Add the hats with your other hand, still at half speed.","Move up to three-quarter speed, then full speed.","Play the Main groove along with the song, and drop in the Fill before each chorus."]}
            """#),
            piano: try Coach.parsePiano(#"""
            {"style":"Soft, held electric-piano chords with a gentle push on the off-beat.",
             "bars":[{"chord":"Am7","left":[45],"right":[57,60,64,67],"steps":[1,7,11]},{"chord":"Fmaj7","left":[41],"right":[57,60,64,65],"steps":[1,7,11]},
                     {"chord":"Dm7","left":[38],"right":[57,60,62,65],"steps":[1,7]},{"chord":"E7","left":[40],"right":[56,59,62,64],"steps":[1,7]}],
             "practice":["Play only the left-hand notes, one per chord, along with the song.","Learn the four right-hand shapes; notice how few fingers move between them.","Put the hands together at half speed, then add the off-beat push."]}
            """#, song: song)
        ), song: folder)
        let coach = CoachSession(session: session)
        coach.tempo = { 94 }
        coach.setFolder(folder)
        recording.setDrumKit(25)
        coach.demonstrate = false
        coach.toggle(.drums(0))
        let stemLibrary = StemLibrarySession(secrets: secrets, root: projects)
        bridge.link(stemLibrary: stemLibrary, hub: hub)
        let voiceToStem = VoiceToStemSession()
        let bar = DeckMath.barDuration(bpm: 94)
        let step = bar / 16.0
        let demoHits: [DrumHit] = [
            DrumHit(time: 0 * step, pad: 0, velocity: 118),
            DrumHit(time: 2 * step, pad: 2, velocity: 82),
            DrumHit(time: 4 * step, pad: 1, velocity: 108),
            DrumHit(time: 6 * step, pad: 2, velocity: 84),
            DrumHit(time: 7 * step, pad: 0, velocity: 96),
            DrumHit(time: 8 * step, pad: 0, velocity: 114),
            DrumHit(time: 10 * step, pad: 2, velocity: 85),
            DrumHit(time: 12 * step, pad: 8, velocity: 104),
            DrumHit(time: 14 * step, pad: 5, velocity: 98),
            DrumHit(time: 15 * step, pad: 3, velocity: 92),
        ]
        voiceToStem.loadDemoState(
            mode: .beatbox,
            analysis: VoiceAnalysisResult(drumHits: demoHits, duration: bar, bars: 1),
            status: "10 hits (3 kick, 1 snare, 4 hat, 1 clap, 1 tom) · 2 bars"
        )
        return Scene(bridge: bridge, hub: hub, session: session, prompter: prompter, chords: chords, splitter: splitter,
                     recording: recording, coach: coach, stemLibrary: stemLibrary, voiceToStem: voiceToStem, keep: lyricsLink)
    }
}
