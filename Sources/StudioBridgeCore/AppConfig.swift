import Foundation

/// Which piece of studio hardware a MIDI port belongs to.
public enum DeviceRole: String, Codable {
    case piano   // Yamaha P-125
    case pads    // Maschine Mikro MK3 in MIDI mode
}

/// User-editable settings, stored as config.json. Every key is optional in the file so that a
/// config written by an older build keeps loading when later phases add settings.
public struct AppConfig: Codable, Equatable {
    /// A port whose name contains any of these (ignoring case) is treated as the piano.
    public var pianoNameMatches = ["Digital Piano", "P-125", "P125"]
    /// A port whose name contains any of these (ignoring case) is treated as the pad controller.
    public var padsNameMatches = ["Maschine Mikro"]
    /// Virtual port carrying the piano's notes. In Live: enable "Track".
    public var keysPortName = "StudioBridge Keys"
    /// Virtual port carrying pad / macro messages. In Live: enable "Remote".
    public var controlPortName = "StudioBridge Control"
    /// Keyboard split: zones, channels and octave shifts.
    public var split = SplitSettings()
    /// The song's key, highlighted on the on-screen keyboard.
    public var key = MusicalKey()
    /// The note each hardware pad sends, pad 1 first. Filled in by "Learn pads".
    public var padNotes = PadMapper.defaultNotes
    /// What each pad does, pad 1 first.
    public var padActions = PadAction.defaultLayout
    /// An audio device whose name contains any of these is treated as the mixer (Yamaha MG10XU).
    public var mixerNameMatches = ["MG-XU", "MG10XU"]
    /// The karaoke deck's saved state.
    public var deck = DeckSettings()
    /// Songwriting settings. API keys are never stored here; they live in the Keychain.
    public var song = SongSettings()
    /// The stem splitter service. Its secret is in the Keychain, not here.
    public var splitter = SplitterSettings()
    /// Local stem library folder (Splice, Loopcloud, Maschine, etc.). API keys live in Keychain.
    public var stemLibrary = StemLibrarySettings()

    public static let `default` = AppConfig()

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppConfig()
        pianoNameMatches = try values.decodeIfPresent([String].self, forKey: .pianoNameMatches) ?? fallback.pianoNameMatches
        padsNameMatches = try values.decodeIfPresent([String].self, forKey: .padsNameMatches) ?? fallback.padsNameMatches
        keysPortName = try values.decodeIfPresent(String.self, forKey: .keysPortName) ?? fallback.keysPortName
        controlPortName = try values.decodeIfPresent(String.self, forKey: .controlPortName) ?? fallback.controlPortName
        split = try values.decodeIfPresent(SplitSettings.self, forKey: .split) ?? fallback.split
        key = try values.decodeIfPresent(MusicalKey.self, forKey: .key) ?? fallback.key
        key = MusicalKey(root: key.root, scale: key.scale)
        padNotes = try values.decodeIfPresent([UInt8].self, forKey: .padNotes) ?? fallback.padNotes
        padActions = try values.decodeIfPresent([PadAction].self, forKey: .padActions) ?? fallback.padActions
        mixerNameMatches = try values.decodeIfPresent([String].self, forKey: .mixerNameMatches) ?? fallback.mixerNameMatches
        deck = try values.decodeIfPresent(DeckSettings.self, forKey: .deck) ?? fallback.deck
        song = try values.decodeIfPresent(SongSettings.self, forKey: .song) ?? fallback.song
        splitter = try values.decodeIfPresent(SplitterSettings.self, forKey: .splitter) ?? fallback.splitter
        stemLibrary = try values.decodeIfPresent(StemLibrarySettings.self, forKey: .stemLibrary) ?? fallback.stemLibrary
        // A hand-edited list of the wrong length would leave pads without a note or an action.
        if padNotes.count != PadMapper.padCount { padNotes = fallback.padNotes }
        if padActions.count != PadMapper.padCount { padActions = fallback.padActions }
    }

    /// The role of a hardware port, or nil if it is not one of ours.
    /// StudioBridge's own virtual ports never match, so the app cannot feed itself.
    public func role(forPortNamed name: String) -> DeviceRole? {
        let lowered = name.lowercased()
        if lowered == keysPortName.lowercased() || lowered == controlPortName.lowercased() { return nil }
        if padsNameMatches.contains(where: { !$0.isEmpty && lowered.contains($0.lowercased()) }) { return .pads }
        if pianoNameMatches.contains(where: { !$0.isEmpty && lowered.contains($0.lowercased()) }) { return .piano }
        return nil
    }

    /// ~/Library/Application Support/StudioBridge AI/config.json
    public static var defaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("StudioBridge AI", isDirectory: true).appendingPathComponent("config.json")
    }

    /// Reads the config, writing the defaults first if there is no file yet.
    /// A file that cannot be read is left untouched and the defaults are used for this run.
    public static func load(from url: URL = AppConfig.defaultURL) -> AppConfig {
        if let data = try? Data(contentsOf: url) {
            return (try? JSONDecoder().decode(AppConfig.self, from: data)) ?? .default
        }
        try? AppConfig.default.save(to: url)
        return .default
    }

    public func save(to url: URL = AppConfig.defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
