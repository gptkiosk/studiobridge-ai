import Combine
import Foundation

/// Saved settings for the songwriting screens.
public struct SongSettings: Codable, Equatable {
    /// The OpenRouter model used for writing. "openrouter/free" lets OpenRouter pick a free one.
    public var model = OpenRouter.defaultModel
    /// The song folder that was open last.
    public var lastProject = ""
    /// How many beats the teleprompter stays on each line.
    public var beatsPerLine = 8
    /// The singer's range, used for guide melodies.
    public var voice = VoiceRange.medium

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = SongSettings()
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? fallback.model
        if model.trimmingCharacters(in: .whitespaces).isEmpty { model = fallback.model }
        lastProject = try values.decodeIfPresent(String.self, forKey: .lastProject) ?? fallback.lastProject
        beatsPerLine = min(max(try values.decodeIfPresent(Int.self, forKey: .beatsPerLine) ?? fallback.beatsPerLine, 1), 32)
        voice = (try? values.decodeIfPresent(VoiceRange.self, forKey: .voice)) ?? fallback.voice
    }
}

/// The "Inspired By" flow: find a reference song, ask the AI for an original starting point,
/// and keep the result on disk. Main thread only.
public final class SongSession: ObservableObject {
    public enum Status: Equatable {
        case idle
        case working(String)
        case failed(String)
        case done(String)
    }

    @Published public var query = ""
    /// What the user wants the song to be about (optional).
    @Published public var theme = ""
    /// Lyrical songwriting category / angle (Auto, Storytelling, Catchy Hook, Heartbreak, etc.).
    @Published public var lyricAngle: LyricStyleAngle = .auto
    /// Optional musician-recorded piano, drum, guitar, or beatbox hook to seed the new song.
    @Published public var recordedHook: RecordedHook?
    @Published public private(set) var matches: [SongMatch] = []
    @Published public private(set) var selected: SongMatch?
    @Published public private(set) var status = Status.idle
    @Published public private(set) var blueprint: VibeBlueprint?
    @Published public private(set) var projectFolder: URL?
    @Published public private(set) var hasKey = false
    @Published public private(set) var model: String
    /// OpenRouter's models, filled in by `loadModels()`.
    @Published public private(set) var models: [ModelInfo] = []
    @Published public private(set) var modelsLoading = false
    @Published public private(set) var modelsError: String?
    /// Singing directions for the current lyrics, if they have been made.
    @Published public private(set) var guide: SingingGuide?
    @Published public private(set) var voice: VoiceRange
    /// The lyrics as edited by the user.
    @Published public private(set) var lyrics = ""

    /// Called when a blueprint is created or reopened, so tempo and key can be applied elsewhere.
    public var onBlueprint: ((VibeBlueprint) -> Void)?
    public var onSettingsChanged: ((SongSettings) -> Void)?
    /// Called with a newly generated audio file, so it can be loaded into the deck. The last
    /// value is true when the user asked for it to be split into parts straight away.
    public var onAudioGenerated: ((URL, MusicGenerator.Kind, Bool) -> Void)?

    private let client: HTTPClient
    private let musicClient: HTTPClient
    private let secrets: SecretStore
    private let root: URL
    private var settings: SongSettings
    private var request = 0
    private var pendingLyricsSave: DispatchWorkItem?
    private var signIn: LoopbackCallbackServer?

    /// - Parameter musicClient: used for music generation, which can take several minutes.
    public init(settings: SongSettings = SongSettings(), client: HTTPClient = URLSessionHTTPClient(),
                musicClient: HTTPClient? = nil,
                secrets: SecretStore = KeychainStore(), root: URL = ProjectStore.defaultRoot) {
        self.settings = settings
        self.client = client
        self.musicClient = musicClient ?? (client is URLSessionHTTPClient ? URLSessionHTTPClient(timeout: 900) : client)
        self.secrets = secrets
        self.root = root
        model = settings.model
        voice = settings.voice
        hasKey = !(secrets.read(KeychainStore.openRouterAccount) ?? "").isEmpty
    }

    /// Reopens the song that was open last time. Call after `onBlueprint` is set.
    public func restore() {
        guard !settings.lastProject.isEmpty else { return }
        let folder = URL(fileURLWithPath: settings.lastProject, isDirectory: true)
        openProject(at: folder, persist: false)
    }

    /// Root folder where all song project folders live.
    public var projectsRoot: URL {
        return root
    }

    /// Lists all saved song project folders, most recently modified first.
    public func savedProjects() -> [URL] {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let valid = items.filter { url in
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return isDir && ProjectStore.load(url) != nil
        }
        return valid.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
    }

    /// Opens an existing saved song folder and applies its blueprint, lyrics, and singing guide.
    @discardableResult
    public func openProject(at folder: URL, persist: Bool = true) -> Bool {
        flush()
        guard let saved = ProjectStore.load(folder) else { return false }
        projectFolder = folder          // before the lyrics, so their saved timings can be found
        blueprint = saved.blueprint
        lyrics = saved.lyrics
        theme = saved.blueprint.theme ?? ""
        guide = ProjectStore.loadGuide(in: folder)
        if persist {
            settings.lastProject = folder.path
            onSettingsChanged?(settings)
        }
        onBlueprint?(saved.blueprint)
        return true
    }

    /// Closes the currently open song (e.g., right after cleaning it up to Trash).
    public func closeProject() {
        flush()
        projectFolder = nil
        blueprint = nil
        lyrics = ""
        guide = nil
        theme = ""
        settings.lastProject = ""
        onSettingsChanged?(settings)
    }

    public var isWorking: Bool {
        if case .working = status { return true }
        return false
    }

    public var chordsFile: URL? {
        guard let folder = projectFolder, blueprint?.chords.isEmpty == false else { return nil }
        let url = ProjectStore.chordsFile(in: folder)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Key and model

    /// Stores the key in the Keychain. The text is not kept anywhere else.
    public func saveKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if secrets.save(trimmed, for: KeychainStore.openRouterAccount) {
            hasKey = true
            status = .done("Key saved in your Keychain.")
        } else {
            status = .failed("The key could not be saved to the Keychain.")
        }
    }

    /// Signs in through the browser: OpenRouter creates a key for this app and hands it back to
    /// a short-lived listener on this Mac. `open` shows the sign-in page.
    public func signInWithOpenRouter(open: @escaping (URL) -> Void) {
        signIn?.cancel()
        request += 1
        let current = request
        let verifier = OpenRouterSignIn.makeVerifier()
        let state = OpenRouterSignIn.makeVerifier()
        let server = LoopbackCallbackServer(state: state)
        signIn = server
        status = .working("Finish signing in on the OpenRouter page in your browser…")
        server.start(ready: { [weak self] port in
            guard let self = self, current == self.request else { return }
            guard let port = port else {
                self.signIn = nil
                self.status = .failed("Sign-in could not start on this Mac. Paste a key instead.")
                return
            }
            open(OpenRouterSignIn.authorizationURL(port: port, challenge: OpenRouterSignIn.challenge(for: verifier), state: state))
        }, completion: { [weak self] code in
            guard let self = self, current == self.request else { return }
            self.signIn = nil
            guard let code = code else {
                self.status = .failed("Sign-in was not finished. Try again, or paste a key instead.")
                return
            }
            self.status = .working("Getting your key from OpenRouter…")
            self.client.send(OpenRouterSignIn.exchangeRequest(code: code, verifier: verifier)) { [weak self] result in
                guard let self = self, current == self.request else { return }
                switch result {
                case let .failure(error):
                    self.status = .failed(error.localizedDescription)
                case let .success((data, response)):
                    do {
                        self.saveKey(try OpenRouterSignIn.key(from: data, status: response.statusCode))
                    } catch {
                        self.status = .failed(error.localizedDescription)
                    }
                }
            }
        })
    }

    public func removeKey() {
        secrets.delete(KeychainStore.openRouterAccount)
        hasKey = false
        status = .idle
    }

    /// Fetches the model list. It is public, so this works before a key is saved.
    public func loadModels(force: Bool = false) {
        guard !modelsLoading, force || models.isEmpty else { return }
        modelsLoading = true
        modelsError = nil
        ModelCatalog.load(using: client) { [weak self] result in
            guard let self = self else { return }
            self.modelsLoading = false
            switch result {
            case let .success(found): self.models = found
            case let .failure(error): self.modelsError = error.localizedDescription
            }
        }
    }

    public func setModel(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        model = trimmed.isEmpty ? OpenRouter.defaultModel : trimmed
        settings.model = model
        onSettingsChanged?(settings)
    }

    // MARK: Lookup

    public func search() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            status = .failed("Type a song title and artist first.")
            return
        }
        request += 1
        let current = request
        status = .working("Looking up the song…")
        SongLookup.search(term, using: client) { [weak self] result in
            guard let self = self, current == self.request else { return }
            switch result {
            case let .success(found):
                self.matches = found
                self.selected = found.first
                self.status = found.isEmpty
                    ? .failed("No song found. You can still create a blueprint from what you typed.")
                    : .idle
            case let .failure(error):
                self.matches = []
                self.selected = nil
                self.status = .failed(error.localizedDescription)
            }
        }
    }

    public func select(_ match: SongMatch) {
        selected = match
    }

    /// Use the typed text itself as the reference, for when the search does not list the song.
    public func useTypedText() {
        selected = nil
    }

    // MARK: Blueprint

    /// The reference used for writing: the chosen match, or the typed text if nothing was found.
    public var reference: SongMatch? {
        if let selected = selected { return selected }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? nil : SongMatch(id: 0, title: term, artist: "")
    }

    /// True when the user has either a typed/selected style reference, a recorded instrument hook, or both.
    public var canCreateBlueprint: Bool {
        return reference != nil || recordedHook != nil
    }

    public func createBlueprint() {
        let song = reference
        let hook = recordedHook
        guard song != nil || hook != nil else {
            status = .failed("Type a style reference song or record a Piano, Drum, or Guitar hook first.")
            return
        }
        guard let key = secrets.read(KeychainStore.openRouterAccount), !key.isEmpty else {
            hasKey = false
            status = .failed("Add your OpenRouter key first.")
            return
        }
        request += 1
        let current = request
        status = .working(hook != nil
            ? "Writing an original song built around your \(hook!.instrument.title.lowercased()) hook… this can take up to a minute."
            : "Writing an original song idea… this can take up to a minute.")
        let subject = theme.trimmingCharacters(in: .whitespacesAndNewlines)
        Songwriter.blueprint(for: song, theme: subject, hook: hook, angle: lyricAngle, model: model, apiKey: key, using: client) { [weak self] result in
            guard let self = self, current == self.request else { return }
            switch result {
            case let .failure(error):
                self.status = .failed(error.localizedDescription)
            case var .success(blueprint):
                if let song = song {
                    let details = [song.genre, song.year].filter { !$0.isEmpty }.joined(separator: ", ")
                    blueprint.reference = "\"\(song.title)\"" + (song.artist.isEmpty ? "" : " by \(song.artist)") + (details.isEmpty ? "" : " (\(details))")
                } else if let hook = hook {
                    blueprint.reference = hook.summary
                }
                blueprint.theme = subject.isEmpty ? nil : subject
                blueprint.hookDescription = (hook?.usageMode.includesNotesPrompt == true) ? hook?.promptDescription : nil
                blueprint.hookInstrument = hook?.instrument
                blueprint.hookUsageMode = hook?.usageMode
                self.adopt(blueprint)
            }
        }
    }

    /// URL and stem slot for the song's actual recorded hook WAV when Hook Mode includes actual audio.
    public var activeHookLayer: (url: URL, slot: Int)? {
        if let folder = projectFolder,
           let bp = blueprint,
           (bp.hookUsageMode ?? .both).includesActualAudio,
           let fileName = bp.hookAudioFile {
            let url = folder.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: url.path) {
                return (url, (bp.hookInstrument ?? .piano).stemSlot)
            }
        }
        if let hook = recordedHook,
           hook.usageMode.includesActualAudio,
           let url = hook.audioURL,
           FileManager.default.fileExists(atPath: url.path) {
            return (url, hook.instrument.stemSlot)
        }
        return nil
    }

    private func adopt(_ new: VibeBlueprint) {
        var savedBlueprint = new
        blueprint = savedBlueprint
        guide = nil
        lyrics = savedBlueprint.lyricsText
        do {
            let folder = try ProjectStore.save(savedBlueprint, lyrics: lyrics, root: root)
            if let hook = recordedHook,
               hook.usageMode.includesActualAudio,
               let src = hook.audioURL,
               FileManager.default.fileExists(atPath: src.path) {
                let fileName = "Hook - \(hook.instrument.title).wav"
                let dest = folder.appendingPathComponent(fileName)
                if FileManager.default.fileExists(atPath: dest.path) {
                    try? FileManager.default.removeItem(at: dest)
                }
                if (try? FileManager.default.copyItem(at: src, to: dest)) != nil {
                    savedBlueprint.hookAudioFile = fileName
                    blueprint = savedBlueprint
                    _ = try? ProjectStore.save(savedBlueprint, lyrics: lyrics, root: root)
                }
            }
            projectFolder = folder
            settings.lastProject = folder.path
            onSettingsChanged?(settings)
            status = .done("Saved to \(folder.lastPathComponent).")
        } catch {
            projectFolder = nil
            status = .failed("The song was created but could not be saved: \(error.localizedDescription)")
        }
        onBlueprint?(savedBlueprint)
    }

    // MARK: Singing guide and rewrites

    public func setVoice(_ range: VoiceRange) {
        guard range != voice else { return }
        voice = range
        settings.voice = range
        onSettingsChanged?(settings)
    }

    private func readyKey() -> String? {
        guard let key = secrets.read(KeychainStore.openRouterAccount), !key.isEmpty else {
            hasKey = false
            status = .failed("Sign in to OpenRouter first.")
            return nil
        }
        return key
    }

    /// Asks the chosen AI model something on behalf of another screen, with the same retries as
    /// the songwriting requests. Fails straight away when nobody is signed in.
    public func ask<Value>(system: String, user: String, read: @escaping (String) throws -> Value,
                           completion: @escaping (Result<Value, Error>) -> Void) {
        guard let key = secrets.read(KeychainStore.openRouterAccount), !key.isEmpty else {
            completion(.failure(ServiceError("Sign in to OpenRouter on the Create tab first.")))
            return
        }
        OpenRouter.ask(model: model, system: system, user: user, apiKey: key, using: client, read: read, completion: completion)
    }

    /// Asks the AI how to sing each line, with a guide melody in the song's key.
    public func createSingingGuide() {
        guard let blueprint = blueprint else {
            status = .failed("Create a song idea first.")
            return
        }
        let words = lyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else {
            status = .failed("There are no lyrics yet.")
            return
        }
        guard let key = readyKey() else { return }
        request += 1
        let current = request
        let range = voice.notes
        status = .working("Working out how to sing it…")
        OpenRouter.ask(model: model, system: VocalCoach.guideSystem,
                       user: VocalCoach.guidePrompt(blueprint: blueprint, lyrics: words, voice: voice),
                       apiKey: key, using: client,
                       read: { try SingingGuide.parse(reply: $0, range: range) }) { [weak self] result in
            guard let self = self, current == self.request else { return }
            switch result {
            case let .failure(error):
                self.status = .failed(error.localizedDescription)
            case let .success(guide):
                self.guide = guide
                if let folder = self.projectFolder { try? ProjectStore.saveGuide(guide, in: folder) }
                self.status = .done("Singing guide ready.")
            }
        }
    }

    /// Writes a complete new set of lyrics for the current song, keeping its music. The previous
    /// lyrics are kept beside the song as "Lyrics (previous).txt".
    public func writeNewLyrics() {
        guard var blueprint = blueprint else {
            status = .failed("Create a song idea first.")
            return
        }
        guard let key = readyKey() else { return }
        request += 1
        let current = request
        let before = lyrics
        let subject = theme.trimmingCharacters(in: .whitespacesAndNewlines)
        status = .working("Writing new lyrics…")
        OpenRouter.ask(model: model, system: Songwriter.lyricsSystem,
                       user: Songwriter.lyricsPrompt(blueprint: blueprint, theme: subject, angle: lyricAngle),
                       apiKey: key, using: client, read: { try VibeBlueprint.parseLyrics(reply: $0) }) { [weak self] result in
            guard let self = self, current == self.request else { return }
            switch result {
            case let .failure(error):
                self.status = .failed(error.localizedDescription)
            case let .success(text):
                guard self.lyrics == before else {
                    self.status = .failed("The lyrics changed while new ones were being written, so nothing was replaced.")
                    return
                }
                if let folder = self.projectFolder {
                    try? Data(before.utf8).write(to: folder.appendingPathComponent("Lyrics (previous).txt"), options: .atomic)
                    blueprint.theme = subject.isEmpty ? nil : subject
                    self.blueprint = blueprint
                    _ = try? ProjectStore.save(blueprint, lyrics: text, root: folder.deletingLastPathComponent())
                }
                self.guide = nil
                self.setLyrics(text)
                self.status = .done("New lyrics written. The old ones are saved as \"Lyrics (previous).txt\".")
            }
        }
    }

    /// Asks the AI for a replacement for one lyric line and puts it into the lyrics.
    public func rewriteLine(_ id: Int, style: VocalCoach.Rewrite) {
        let sheet = LyricSheet(text: lyrics)
        guard sheet.lines.indices.contains(id) else { return }
        guard let key = readyKey() else { return }
        let line = sheet.lines[id]
        let previous = id > 0 && sheet.lines[id - 1].section == line.section ? sheet.lines[id - 1].text : nil
        if style == .rhyme && previous == nil {
            status = .failed("There is no line above this one in its section to rhyme with.")
            return
        }
        request += 1
        let current = request
        let before = lyrics
        status = .working("Rewriting the line…")
        OpenRouter.ask(model: model, system: VocalCoach.rewriteSystem,
                       user: VocalCoach.rewritePrompt(line: line.text, previous: previous, section: sheet.sections[line.section].name, style: style),
                       apiKey: key, using: client, read: { try VocalCoach.cleanLine($0) }) { [weak self] result in
            guard let self = self, current == self.request else { return }
            switch result {
            case let .failure(error):
                self.status = .failed(error.localizedDescription)
            case let .success(newLine):
                guard self.lyrics == before else {
                    self.status = .failed("The lyrics changed while the line was being rewritten, so nothing was replaced.")
                    return
                }
                self.setLyrics(LyricSheet.replacing(line: id, with: newLine, in: before))
                self.status = .done("Line rewritten. It was: \(line.text)")
            }
        }
    }

    // MARK: Music

    /// Generates audio for the current song with a paid OpenRouter music model, saves it in the
    /// song's folder and hands it to the deck.
    /// - Parameter thenSplit: hand the result on to the stem splitter as soon as it is saved.
    public func generateMusic(_ kind: MusicGenerator.Kind, thenSplit: Bool = false) {
        guard let blueprint = blueprint, let folder = projectFolder else {
            status = .failed("Create a song idea first.")
            return
        }
        if kind == .song && lyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            status = .failed("There are no lyrics to sing. Add some on the Lyrics tab.")
            return
        }
        guard let key = secrets.read(KeychainStore.openRouterAccount), !key.isEmpty else {
            hasKey = false
            status = .failed("Sign in to OpenRouter first.")
            return
        }
        request += 1
        let current = request
        status = .working("Making the \(kind.title.lowercased())… this can take a few minutes.")
        let prompt = MusicGenerator.prompt(for: kind, blueprint: blueprint, lyrics: lyrics)
        musicClient.send(MusicGenerator.request(for: kind, prompt: prompt, apiKey: key)) { [weak self] result in
            guard let self = self else { return }
            let log = folder.appendingPathComponent("Generation log.txt")
            switch result {
            case let .failure(error):
                Self.append("time: \(ISO8601DateFormatter().string(from: Date()))\nmodel: \(kind.model)\nfailed before any answer: \(error.localizedDescription)\n\n", to: log)
                if current == self.request { self.status = .failed(error.localizedDescription) }
            case let .success((data, response)):
                let outcome = Result { try MusicGenerator.parse(body: data, status: response.statusCode) }
                Self.append(MusicGenerator.diagnostics(kind: kind, status: response.statusCode, body: data, result: outcome), to: log)
                // The audio is kept even if the user pressed Cancel meanwhile: it has been paid for.
                switch outcome {
                case let .failure(error):
                    if current == self.request { self.status = .failed(error.localizedDescription) }
                case let .success(output):
                    let file = folder.appendingPathComponent(kind.fileName + "." + output.fileExtension)
                    do {
                        try output.audio.write(to: file, options: .atomic)
                    } catch {
                        if current == self.request { self.status = .failed("The audio arrived but could not be saved: \(error.localizedDescription)") }
                        return
                    }
                    if current == self.request {
                        self.status = .done(thenSplit
                            ? "\(kind.title) saved. Now splitting it into parts…"
                            : "\(kind.title) saved and loaded on the Karaoke tab.")
                    }
                    self.onAudioGenerated?(file, kind, thenSplit)
                }
            }
        }
    }

    private static func append(_ text: String, to url: URL) {
        let existing = (try? Data(contentsOf: url)) ?? Data()
        try? (existing + Data(text.utf8)).write(to: url, options: .atomic)
    }

    public func cancel() {
        signIn?.cancel()
        signIn = nil
        request += 1
        if isWorking { status = .idle }
    }

    // MARK: Lyrics

    public func setLyrics(_ text: String) {
        guard text != lyrics else { return }
        lyrics = text
        pendingLyricsSave?.cancel()
        guard let folder = projectFolder else { return }
        let work = DispatchWorkItem { try? ProjectStore.saveLyrics(text, in: folder) }
        pendingLyricsSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    // MARK: Lyric timings

    private struct StoredTimings: Codable {
        var lines: [String]
        var times: [Double]
    }

    private var timingsFile: URL? {
        return projectFolder?.appendingPathComponent("Lyrics timing.json")
    }

    /// Saved line start times, if they were made for exactly these lines.
    public func storedTimings(for lines: [String]) -> [Double]? {
        guard let file = timingsFile, let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode(StoredTimings.self, from: data),
              stored.lines == lines, stored.times.count == lines.count else { return nil }
        return stored.times
    }

    public func storeTimings(_ times: [Double], for lines: [String]) {
        guard let file = timingsFile else { return }
        if times.isEmpty {
            try? FileManager.default.removeItem(at: file)
        } else if let data = try? JSONEncoder().encode(StoredTimings(lines: lines, times: times)) {
            try? data.write(to: file, options: .atomic)
        }
    }

    public func flush() {
        guard let work = pendingLyricsSave, !work.isCancelled else { return }
        work.perform()
        pendingLyricsSave = nil
    }
}

/// Shows which lyric line is current. With audio in the deck it follows the playback position,
/// so rewinding or restarting the music moves the words too. Without audio it steps through the
/// lines at the tempo. Main thread only.
public final class Teleprompter: ObservableObject {
    @Published public private(set) var sheet = LyricSheet(text: "")
    /// The id of the highlighted line; nil before the first line is due.
    @Published public private(set) var currentLine: Int?
    /// Smooth 0...1 progress through the active line, for fluid karaoke-style tracking.
    @Published public private(set) var lineProgress: Double = 0
    @Published public private(set) var isScrolling = false
    @Published public private(set) var beatsPerLine: Int
    /// The moment each line starts, in seconds of the song, when they have been tapped in.
    /// Empty when there are none; then lines are spread evenly from `startOffset`.
    @Published public private(set) var timings: [Double] = []
    /// Where the first line starts when there are no tapped timings.
    @Published public private(set) var startOffset: Double = 0
    /// True while the user is tapping in the start of each line.
    @Published public private(set) var isTapping = false

    /// Supplies the tempo each time a line is scheduled, so tempo changes take effect at once.
    public var tempo: () -> Int = { 100 }
    /// Called when scrolling starts or stops from the screen or by reaching the end.
    public var onScrollingChanged: ((Bool) -> Void)?
    public var onBeatsPerLineChanged: ((Int) -> Void)?
    /// Called with the line texts and their start times when timings are tapped in or cleared.
    public var onTimingsChanged: (([String], [Double]) -> Void)?

    private var run = 0
    private var tapped: [Double] = []

    public init(beatsPerLine: Int = 8) {
        self.beatsPerLine = min(max(beatsPerLine, 1), 32)
    }

    public var hasTimings: Bool {
        return !timings.isEmpty && timings.count == sheet.lines.count
    }

    public func setText(_ text: String) {
        let new = LyricSheet(text: text)
        guard new != sheet else { return }
        let sameLines = new.lines.map { $0.text } == sheet.lines.map { $0.text }
        sheet = new
        if !sameLines {
            // Timings belong to particular words; changed lyrics need them tapped in again.
            timings = []
            isTapping = false
        }
        if let line = currentLine, line >= new.lines.count { currentLine = new.lines.isEmpty ? nil : 0 }
    }

    public func setBeatsPerLine(_ value: Int) {
        beatsPerLine = min(max(value, 1), 32)
        onBeatsPerLineChanged?(beatsPerLine)
    }

    // MARK: Following the music

    /// Called as playback moves. Picks the line that belongs at `position` seconds and updates
    /// smooth progress through that line.
    public func follow(position: Double) {
        guard !isTapping, !sheet.lines.isEmpty else { return }
        let line: Int?
        let progress: Double
        if hasTimings {
            // A slight lead, so the line is lit just before it is sung.
            let pos = position + 0.15
            line = timings.lastIndex { $0 <= pos }
            if let idx = line {
                let start = timings[idx]
                let end: Double
                if idx + 1 < timings.count {
                    end = max(start + 0.25, timings[idx + 1])
                } else {
                    let fallbackSpan = 60.0 / Double(max(tempo(), 1)) * Double(beatsPerLine)
                    end = start + fallbackSpan
                }
                progress = min(max((pos - start) / (end - start), 0), 1)
            } else {
                progress = 0
            }
        } else {
            let secondsPerLine = 60.0 / Double(max(tempo(), 1)) * Double(beatsPerLine)
            let elapsed = position - startOffset
            if elapsed < 0 {
                line = nil
                progress = 0
            } else {
                let idx = min(Int(elapsed / secondsPerLine), sheet.lines.count - 1)
                line = idx
                let lineStart = Double(idx) * secondsPerLine
                progress = min(max((elapsed - lineStart) / secondsPerLine, 0), 1)
            }
        }
        if line != currentLine { currentLine = line }
        if abs(progress - lineProgress) > 0.015 || (progress == 0 && lineProgress != 0) {
            lineProgress = progress
        }
    }

    /// Shifts all lyric timings (or the start offset) earlier (negative) or later (positive) by `delta` seconds.
    public func nudgeTimings(by delta: Double) {
        if hasTimings {
            let shifted = timings.map { max(0, $0 + delta) }
            timings = shifted
            onTimingsChanged?(sheet.lines.map { $0.text }, shifted)
        } else {
            startOffset = max(0, startOffset + delta)
        }
    }

    /// The song time at which a line starts, for jumping the music to it.
    public func startTime(ofLine id: Int) -> Double? {
        guard sheet.lines.indices.contains(id) else { return nil }
        if hasTimings { return timings[id] }
        return startOffset + Double(id) * 60.0 / Double(max(tempo(), 1)) * Double(beatsPerLine)
    }

    /// Start and end time (in seconds) for a single lyric line, used for line-by-line vocal looping.
    public func timeRange(ofLine id: Int, totalDuration: Double = 0) -> (start: Double, end: Double)? {
        guard let start = startTime(ofLine: id) else { return nil }
        let fallbackSpan = max(1.0, 60.0 / Double(max(tempo(), 1)) * Double(beatsPerLine))
        let rawEnd: Double
        if id + 1 < sheet.lines.count, let nextStart = startTime(ofLine: id + 1), nextStart > start + 0.35 {
            rawEnd = nextStart
        } else {
            rawEnd = start + fallbackSpan
        }
        let end = totalDuration > start + 0.5 ? min(rawEnd, totalDuration) : rawEnd
        return (start: start, end: max(start + 0.5, end))
    }

    /// "The singing starts here": anchors the evenly spread lines to a moment in the song.
    public func setStartOffset(_ seconds: Double) {
        startOffset = max(0, seconds)
    }

    /// Timings loaded from disk. Ignored unless there is exactly one per line, in order.
    public func setTimings(_ times: [Double]) {
        guard times.count == sheet.lines.count, times == times.sorted() else { return }
        timings = times
    }

    /// Timings worked out automatically: used and saved like tapped ones.
    public func applyTimings(_ times: [Double]) {
        guard times.count == sheet.lines.count, !times.isEmpty else { return }
        isTapping = false
        timings = times
        onTimingsChanged?(sheet.lines.map { $0.text }, times)
    }

    public func clearTimings() {
        timings = []
        onTimingsChanged?(sheet.lines.map { $0.text }, [])
    }

    /// Starts recording line starts: the user taps once as each line begins while the song plays.
    public func beginTapping() {
        guard !sheet.lines.isEmpty else { return }
        setScrolling(false)
        tapped = []
        isTapping = true
        currentLine = nil
    }

    /// Records that the next line starts now. Finishes by itself after the last line.
    public func tap(at position: Double) {
        guard isTapping, tapped.count < sheet.lines.count else { return }
        tapped.append(max(position, tapped.last ?? 0))
        currentLine = tapped.count - 1
        if tapped.count == sheet.lines.count {
            timings = tapped
            isTapping = false
            onTimingsChanged?(sheet.lines.map { $0.text }, timings)
        }
    }

    public func cancelTapping() {
        isTapping = false
        tapped = []
    }

    /// How many lines have been tapped so far.
    public var tappedCount: Int {
        return tapped.count
    }

    // MARK: Stepping at the tempo (no audio loaded)

    public func jump(toSection index: Int) {
        guard sheet.sections.indices.contains(index), let line = sheet.sections[index].firstLine else { return }
        currentLine = line
        if isScrolling { schedule() }
    }

    public func jump(toLine id: Int) {
        guard sheet.lines.indices.contains(id) else { return }
        currentLine = id
        if isScrolling { schedule() }
    }

    /// Starts or stops the scroll. `notify` is false when the change came from the pad, so the
    /// pad's own state is not told about a change it caused.
    public func setScrolling(_ on: Bool, notify: Bool = true) {
        guard on != isScrolling else { return }
        if on && sheet.lines.isEmpty {
            if !notify { onScrollingChanged?(false) }
            return
        }
        isScrolling = on
        run += 1
        if on {
            if currentLine == nil || currentLine == sheet.lines.count - 1 { currentLine = 0 }
            schedule()
        }
        if notify { onScrollingChanged?(on) }
    }

    private func schedule() {
        run += 1
        let current = run
        let delay = 60.0 / Double(max(tempo(), 1)) * Double(beatsPerLine)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.advance(run: current)
        }
    }

    private func advance(run current: Int) {
        guard current == run, isScrolling else { return }
        let next = (currentLine ?? -1) + 1
        guard next < sheet.lines.count else {
            isScrolling = false
            onScrollingChanged?(false)
            return
        }
        currentLine = next
        schedule()
    }
}
