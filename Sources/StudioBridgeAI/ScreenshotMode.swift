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
            let tabs: [(ConsoleView.ConsoleTab, String)] = [(.song, "create"), (.lyrics, "practice"), (.deck, "mix"), (.hardware, "hardware")]
            for (tab, name) in tabs {
                let size = NSSize(width: 980, height: 720)
                let view = ConsoleView(bridge: scene.bridge, hub: scene.hub, session: scene.session, prompter: scene.prompter,
                                       chords: scene.chords, splitter: scene.splitter, initialTab: tab)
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
        } catch {
            FileHandle.standardError.write(Data("Screenshots failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        exit(0)
    }

    private struct Scene {
        let bridge: BridgeController
        let hub: AudioHub
        let session: SongSession
        let prompter: Teleprompter
        let chords: ChordPlayer
        let splitter: SplitterSession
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
        return Scene(bridge: bridge, hub: hub, session: session, prompter: prompter, chords: chords, splitter: splitter, keep: lyricsLink)
    }
}
