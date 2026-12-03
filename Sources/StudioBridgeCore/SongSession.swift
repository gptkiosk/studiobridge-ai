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

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = SongSettings()
        model = try values.decodeIfPresent(String.self, forKey: .model) ?? fallback.model
        if model.trimmingCharacters(in: .whitespaces).isEmpty { model = fallback.model }
        lastProject = try values.decodeIfPresent(String.self, forKey: .lastProject) ?? fallback.lastProject
        beatsPerLine = min(max(try values.decodeIfPresent(Int.self, forKey: .beatsPerLine) ?? fallback.beatsPerLine, 1), 32)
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
    /// The lyrics as edited by the user.
    @Published public private(set) var lyrics = ""

    /// Called when a blueprint is created or reopened, so tempo and key can be applied elsewhere.
    public var onBlueprint: ((VibeBlueprint) -> Void)?
    public var onSettingsChanged: ((SongSettings) -> Void)?

    private let client: HTTPClient
    private let secrets: SecretStore
    private let root: URL
    private var settings: SongSettings
    private var request = 0
    private var pendingLyricsSave: DispatchWorkItem?
    private var signIn: LoopbackCallbackServer?

    public init(settings: SongSettings = SongSettings(), client: HTTPClient = URLSessionHTTPClient(),
                secrets: SecretStore = KeychainStore(), root: URL = ProjectStore.defaultRoot) {
        self.settings = settings
        self.client = client
        self.secrets = secrets
        self.root = root
        model = settings.model
        hasKey = !(secrets.read(KeychainStore.openRouterAccount) ?? "").isEmpty
    }

    /// Reopens the song that was open last time. Call after `onBlueprint` is set.
    public func restore() {
        guard !settings.lastProject.isEmpty else { return }
        let folder = URL(fileURLWithPath: settings.lastProject, isDirectory: true)
        guard let saved = ProjectStore.load(folder) else { return }
        blueprint = saved.blueprint
        lyrics = saved.lyrics
        projectFolder = folder
        onBlueprint?(saved.blueprint)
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

    public func createBlueprint() {
        guard let song = reference else {
            status = .failed("Type a song title and artist first.")
            return
        }
        guard let key = secrets.read(KeychainStore.openRouterAccount), !key.isEmpty else {
            hasKey = false
            status = .failed("Add your OpenRouter key first.")
            return
        }
        request += 1
        let current = request
        status = .working("Writing an original song idea… this can take up to a minute.")
        Songwriter.blueprint(for: song, model: model, apiKey: key, using: client) { [weak self] result in
            guard let self = self, current == self.request else { return }
            switch result {
            case let .failure(error):
                self.status = .failed(error.localizedDescription)
            case let .success(blueprint):
                self.adopt(blueprint)
            }
        }
    }

    private func adopt(_ new: VibeBlueprint) {
        blueprint = new
        lyrics = new.lyricsText
        do {
            let folder = try ProjectStore.save(new, lyrics: lyrics, root: root)
            projectFolder = folder
            settings.lastProject = folder.path
            onSettingsChanged?(settings)
            status = .done("Saved to \(folder.lastPathComponent).")
        } catch {
            projectFolder = nil
            status = .failed("The song was created but could not be saved: \(error.localizedDescription)")
        }
        onBlueprint?(new)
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

    public func flush() {
        guard let work = pendingLyricsSave, !work.isCancelled else { return }
        work.perform()
        pendingLyricsSave = nil
    }
}

/// Steps through the lyrics in time with the tempo. Main thread only.
public final class Teleprompter: ObservableObject {
    @Published public private(set) var sheet = LyricSheet(text: "")
    /// The id of the highlighted line.
    @Published public private(set) var currentLine: Int?
    @Published public private(set) var isScrolling = false
    @Published public private(set) var beatsPerLine: Int

    /// Supplies the tempo each time a line is scheduled, so tempo changes take effect at once.
    public var tempo: () -> Int = { 100 }
    /// Called when scrolling starts or stops from the screen or by reaching the end.
    public var onScrollingChanged: ((Bool) -> Void)?
    public var onBeatsPerLineChanged: ((Int) -> Void)?

    private var run = 0

    public init(beatsPerLine: Int = 8) {
        self.beatsPerLine = min(max(beatsPerLine, 1), 32)
    }

    public func setText(_ text: String) {
        let new = LyricSheet(text: text)
        guard new != sheet else { return }
        sheet = new
        if let line = currentLine, line >= new.lines.count { currentLine = new.lines.isEmpty ? nil : 0 }
    }

    public func setBeatsPerLine(_ value: Int) {
        beatsPerLine = min(max(value, 1), 32)
        onBeatsPerLineChanged?(beatsPerLine)
    }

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
