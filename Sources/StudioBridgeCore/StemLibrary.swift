import Combine
import Foundation

/// Saved settings for the local stem library. The Freesound API key lives in the Keychain, not here.
public struct StemLibrarySettings: Codable, Equatable {
    /// Path to a local folder of stems/packs (e.g. Splice, Loopcloud, Maschine exports, or Downloads).
    public var libraryFolder = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        libraryFolder = try values.decodeIfPresent(String.self, forKey: .libraryFolder) ?? ""
    }
}

/// Result of importing a stem pack (folder or .zip) and classifying every audio track.
public struct ImportedStemPack: Equatable {
    public let name: String
    public let folder: URL
    public let backing: [URL]
    public let rhythm: [URL]
    public let vocals: [URL]
    public let bpm: Int?
    public let key: MusicalKey?

    public var totalFiles: Int {
        return backing.count + rhythm.count + vocals.count
    }
}

/// An item discovered in the user's Local Stem Library folder.
public struct LocalStemEntry: Identifiable, Equatable {
    public enum Kind: Equatable {
        case pack(trackCount: Int)
        case zip
        case audioFile(StemKind)
    }

    public let id: String
    public let name: String
    public let url: URL
    public let kind: Kind

    public init(url: URL, kind: Kind) {
        self.id = url.path
        self.name = url.deletingPathExtension().lastPathComponent
        self.url = url
        self.kind = kind
    }
}

/// A search result from Freesound.org's free Creative Commons API.
public struct FreesoundItem: Identifiable, Equatable {
    public let id: Int
    public let name: String
    public let duration: Double
    public let username: String
    public let license: String
    public let previewURL: URL?

    public var shortLicense: String {
        let lower = license.lowercased()
        if lower.contains("zero") || lower.contains("cc0") { return "CC0 (Public Domain)" }
        if lower.contains("by-nc") { return "CC BY-NC" }
        if lower.contains("/by/") { return "CC BY" }
        return "Creative Commons"
    }
}

/// Pure helpers for classifying stem filenames, reading BPM/key hints, extracting ZIP packs,
/// scanning a local stem library, and talking to Freesound.org.
public enum StemLibrary {
    public static let freesoundAccount = "freesound-api-key"
    public static let audioExtensions: Set<String> = ["wav", "mp3", "m4a", "aif", "aiff", "flac"]

    /// ~/Documents/studiobridge-ai/stems — default archive where sliced song stems are saved for recall.
    public static var defaultStemsRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("studiobridge-ai/stems", isDirectory: true)
    }

    /// Creates a clean slug like "keep-the-lamp-low-a3f9c2" for archiving sliced stems.
    public static func stemArchiveFolderName(for songName: String) -> String {
        let slug = songName
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let base = slug.isEmpty ? "song" : slug
        let suffix = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(6))
        return "\(base)-\(suffix)"
    }

    // MARK: Filename classification

    private static let vocalTokens = [
        "vocal", "vox", "voice", "singer", "lead_v", "leadv", "choir", "harmony", "acapella", "bgv", "backing_v",
    ]
    private static let rhythmTokens = [
        "drum", "beat", "perc", "kick", "snare", "hat", "hihat", "clap", "tom", "cymbal", "shaker",
        "rhythm", "loop", "bass", "sub", "808",
    ]

    /// Sorts any stem filename into one of StudioBridge's three Mix rows.
    public static func classify(_ filename: String) -> StemKind {
        let lower = filename.lowercased()
        for token in vocalTokens {
            if lower.contains(token) { return .vocals }
        }
        for token in rhythmTokens {
            if lower.contains(token) { return .rhythm }
        }
        return .backing
    }

    /// Reads a BPM hint from a folder or filename (e.g. "94bpm", "120_BPM", "BPM 108").
    public static func detectBPM(in text: String) -> Int? {
        let patterns = [
            #"(?i)(?:^|[^0-9])(\d{2,3})\s*[_-]?\s*bpm(?:\b|[^a-z])"#,
            #"(?i)(?:\b|[^a-z])bpm\s*[_-]?\s*(\d{2,3})(?:$|[^0-9])"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            if let match = regex.firstMatch(in: text, range: range),
               let r = Range(match.range(at: 1), in: text),
               let value = Int(text[r]), value >= 40, value <= 240 {
                return value
            }
        }
        return nil
    }

    /// Reads a musical key hint from a folder or filename (e.g. "Am", "F#m", "C_major", "Bb_min").
    public static func detectKey(in text: String) -> MusicalKey? {
        let pattern = #"(?:^|[\s_\-\(\[])([A-G])([#b]?)\s*[_-]?(maj(?:or)?|min(?:or)?|m)(?=$|[\s_\-\)\]\.])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let noteRange = Range(match.range(at: 1), in: text),
              let accRange = Range(match.range(at: 2), in: text),
              let qualRange = Range(match.range(at: 3), in: text) else {
            return nil
        }
        let noteName = String(text[noteRange]) + String(text[accRange])
        let rootMap: [String: Int] = [
            "C": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4,
            "F": 5, "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11,
        ]
        guard let root = rootMap[noteName] else { return nil }
        let qual = text[qualRange].lowercased()
        let scale: ScaleKind = qual.hasPrefix("min") || qual == "m" ? .minor : .major
        return MusicalKey(root: root, scale: scale)
    }

    // MARK: Folder & ZIP stem pack import

    public static func isAudioFile(_ url: URL) -> Bool {
        return audioExtensions.contains(url.pathExtension.lowercased())
    }

    /// Recursively lists all non-hidden audio files in a folder, skipping macOS archive metadata.
    public static func scanAudioFiles(in folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var found: [URL] = []
        for case let url as URL in enumerator {
            if url.pathComponents.contains("__MACOSX") { continue }
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            if isFile && isAudioFile(url) {
                found.append(url)
            }
        }
        return found.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Imports a folder or `.zip` archive of stems into `destinationRoot/<PackName>/Stems/`.
    public static func importPack(from source: URL, into destinationRoot: URL) throws -> ImportedStemPack {
        let fm = FileManager.default
        let rawName = source.deletingPathExtension().lastPathComponent
        let safeName = ProjectStore.safeName(rawName)
        let packFolder = destinationRoot.appendingPathComponent(safeName, isDirectory: true)
        let stemsFolder = packFolder.appendingPathComponent("Stems", isDirectory: true)
        try fm.createDirectory(at: stemsFolder, withIntermediateDirectories: true, attributes: nil)

        var collected: [URL] = []
        if source.pathExtension.lowercased() == "zip" {
            let temp = fm.temporaryDirectory.appendingPathComponent("studiobridge-unzip-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: temp) }
            try fm.createDirectory(at: temp, withIntermediateDirectories: true, attributes: nil)
            try unzip(source, to: temp)
            let extracted = scanAudioFiles(in: temp)
            for file in extracted {
                let target = uniqueDestination(for: file.lastPathComponent, in: stemsFolder)
                try fm.copyItem(at: file, to: target)
                collected.append(target)
            }
        } else {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: source.path, isDirectory: &isDir), isDir.boolValue else {
                throw ServiceError("Choose a folder of audio stems or a .zip stem pack.")
            }
            let files = scanAudioFiles(in: source)
            for file in files {
                let target = uniqueDestination(for: file.lastPathComponent, in: stemsFolder)
                if file.standardizedFileURL != target.standardizedFileURL {
                    try fm.copyItem(at: file, to: target)
                }
                collected.append(target)
            }
        }

        guard !collected.isEmpty else {
            throw ServiceError("No audio files (WAV, MP3, M4A, AIFF, FLAC) were found in \(source.lastPathComponent).")
        }

        var backing: [URL] = []
        var rhythm: [URL] = []
        var vocals: [URL] = []
        for file in collected {
            switch classify(file.deletingPathExtension().lastPathComponent) {
            case .backing, .metronome: backing.append(file)
            case .rhythm: rhythm.append(file)
            case .vocals: vocals.append(file)
            }
        }

        let hintPool = ([rawName] + collected.map { $0.deletingPathExtension().lastPathComponent }).joined(separator: " ")
        return ImportedStemPack(
            name: rawName,
            folder: packFolder,
            backing: backing,
            rhythm: rhythm,
            vocals: vocals,
            bpm: detectBPM(in: hintPool),
            key: detectKey(in: hintPool)
        )
    }

    private static func uniqueDestination(for filename: String, in folder: URL) -> URL {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: filename).deletingPathExtension().lastPathComponent
        let ext = URL(fileURLWithPath: filename).pathExtension
        var candidate = folder.appendingPathComponent(filename)
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(counter).\(ext)")
            counter += 1
        }
        return candidate
    }

    private static func unzip(_ zip: URL, to destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-qq", "-o", zip.path, "-d", destination.path]
        let stderr = Pipe()
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw ServiceError("Could not unzip \(zip.lastPathComponent): \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    // MARK: Local Library scanner (Splice, Loopcloud, Maschine, custom folder)

    /// Suggests common stem folders on this Mac (StudioBridge Stems archive first, then Splice/Loopcloud/Maschine).
    public static func suggestedLocalFolders() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        try? FileManager.default.createDirectory(at: defaultStemsRoot, withIntermediateDirectories: true, attributes: nil)
        let candidates = [
            defaultStemsRoot,
            home.appendingPathComponent("Splice/sounds", isDirectory: true),
            home.appendingPathComponent("Documents/Loopcloud", isDirectory: true),
            home.appendingPathComponent("Documents/Native Instruments/Maschine 2/Exports", isDirectory: true),
            home.appendingPathComponent("Downloads", isDirectory: true),
        ]
        return candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Scans a user's local library folder for stem-pack folders, `.zip` packs, and individual audio stems.
    public static func scanLocalLibrary(at folder: URL, limit: Int = 200) -> [LocalStemEntry] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var entries: [LocalStemEntry] = []
        let sorted = children.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate > rDate
        }
        for item in sorted {
            if entries.count >= limit { break }
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                let count = scanAudioFiles(in: item).count
                if count > 0 {
                    entries.append(LocalStemEntry(url: item, kind: .pack(trackCount: count)))
                }
            } else if item.pathExtension.lowercased() == "zip" {
                entries.append(LocalStemEntry(url: item, kind: .zip))
            } else if isAudioFile(item) {
                entries.append(LocalStemEntry(url: item, kind: .audioFile(classify(item.deletingPathExtension().lastPathComponent))))
            }
        }
        return entries
    }

    // MARK: Freesound.org API (BYOK)

    public static func freesoundSearchRequest(query: String, apiKey: String) -> URLRequest? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !apiKey.isEmpty else { return nil }
        var components = URLComponents(string: "https://freesound.org/apiv2/search/text/")
        components?.queryItems = [
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "fields", value: "id,name,duration,username,license,previews"),
            URLQueryItem(name: "page_size", value: "20"),
            URLQueryItem(name: "token", value: apiKey),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        return request
    }

    public static func parseFreesoundResults(_ data: Data, status: Int) throws -> [FreesoundItem] {
        if status == 401 || status == 403 {
            throw ServiceError("Freesound did not accept the API key. Check it in Studio Settings.")
        }
        guard (200..<300).contains(status) else {
            throw ServiceError("Freesound search returned HTTP \(status).")
        }
        struct Response: Decodable {
            struct RawItem: Decodable {
                let id: Int
                let name: String
                let duration: Double
                let username: String
                let license: String
                let previews: [String: String]?
            }
            let results: [RawItem]
        }
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        return decoded.results.map { raw in
            let urlString = raw.previews?["preview-hq-mp3"] ?? raw.previews?["preview-lq-mp3"]
            return FreesoundItem(
                id: raw.id,
                name: raw.name,
                duration: raw.duration,
                username: raw.username,
                license: raw.license,
                previewURL: urlString.flatMap { URL(string: $0) }
            )
        }
    }
}

/// Manages stem pack imports, the local Splice/Loopcloud/Maschine library, and Freesound BYOK search.
/// Main thread only.
public final class StemLibrarySession: ObservableObject {
    public enum Status: Equatable {
        case idle
        case working(String)
        case failed(String)
        case done(String)
    }

    @Published public private(set) var libraryFolder: String
    @Published public private(set) var localEntries: [LocalStemEntry] = []
    @Published public private(set) var hasFreesoundKey = false
    @Published public var freesoundQuery = ""
    @Published public private(set) var freesoundResults: [FreesoundItem] = []
    @Published public private(set) var status = Status.idle

    public var onSettingsChanged: ((StemLibrarySettings) -> Void)?
    public var onPackImported: ((ImportedStemPack) -> Void)?
    public var onSingleLoaded: ((URL, Int) -> Void)?

    private let client: HTTPClient
    private let secrets: SecretStore
    private let root: URL
    private var requestToken = 0

    public init(settings: StemLibrarySettings = StemLibrarySettings(),
                client: HTTPClient = URLSessionHTTPClient(timeout: 30),
                secrets: SecretStore = KeychainStore(),
                root: URL = ProjectStore.defaultRoot) {
        self.libraryFolder = settings.libraryFolder.isEmpty ? StemLibrary.defaultStemsRoot.path : settings.libraryFolder
        self.client = client
        self.secrets = secrets
        self.root = root
        self.hasFreesoundKey = !(secrets.read(StemLibrary.freesoundAccount) ?? "").isEmpty
        try? FileManager.default.createDirectory(at: StemLibrary.defaultStemsRoot, withIntermediateDirectories: true, attributes: nil)
        refreshLocalLibrary()
    }

    public var isWorking: Bool {
        if case .working = status { return true }
        return false
    }

    public var settings: StemLibrarySettings {
        var s = StemLibrarySettings()
        s.libraryFolder = libraryFolder
        return s
    }

    // MARK: Local Library

    public func setLibraryFolder(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        libraryFolder = trimmed
        onSettingsChanged?(settings)
        refreshLocalLibrary()
    }

    public func refreshLocalLibrary() {
        guard !libraryFolder.isEmpty else {
            localEntries = []
            return
        }
        let url = URL(fileURLWithPath: libraryFolder, isDirectory: true)
        localEntries = StemLibrary.scanLocalLibrary(at: url)
    }

    // MARK: Stem Pack / ZIP import

    public func importPack(from source: URL, into projectFolder: URL? = nil) {
        guard !isWorking else { return }
        let destinationRoot = projectFolder?.deletingLastPathComponent() ?? root.appendingPathComponent("Imported Packs", isDirectory: true)
        status = .working("Importing \(source.lastPathComponent)…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let pack = try StemLibrary.importPack(from: source, into: destinationRoot)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.status = .done("Loaded \(pack.totalFiles) stems from \(pack.name).")
                    self.onPackImported?(pack)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.status = .failed((error as? ServiceError)?.message ?? error.localizedDescription)
                }
            }
        }
    }

    // MARK: Freesound BYOK

    public func saveFreesoundKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if secrets.save(trimmed, for: StemLibrary.freesoundAccount) {
            hasFreesoundKey = true
            status = .done("Freesound key saved in Keychain.")
        } else {
            status = .failed("Could not save the Freesound key in Keychain.")
        }
    }

    public func removeFreesoundKey() {
        secrets.delete(StemLibrary.freesoundAccount)
        hasFreesoundKey = false
        freesoundResults = []
        status = .idle
    }

    public func searchFreesound() {
        guard !isWorking else { return }
        guard let key = secrets.read(StemLibrary.freesoundAccount), !key.isEmpty else {
            hasFreesoundKey = false
            status = .failed("Add your free Freesound API key in Studio Settings first.")
            return
        }
        guard let request = StemLibrary.freesoundSearchRequest(query: freesoundQuery, apiKey: key) else {
            status = .failed("Type a search term like \"acoustic guitar loop\" or \"90 bpm drums\".")
            return
        }
        requestToken += 1
        let current = requestToken
        status = .working("Searching Freesound…")
        client.send(request) { [weak self] result in
            guard let self = self, current == self.requestToken else { return }
            do {
                let (data, response) = try result.get()
                let items = try StemLibrary.parseFreesoundResults(data, status: response.statusCode)
                self.freesoundResults = items
                self.status = items.isEmpty ? .done("No matching stems found.") : .done("Found \(items.count) Creative Commons sounds.")
            } catch let error as ServiceError {
                self.status = .failed(error.message)
            } catch {
                self.status = .failed("Could not reach Freesound. Check your internet connection.")
            }
        }
    }

    public func downloadFreesound(_ item: FreesoundItem, into slot: Int, projectFolder: URL?) {
        guard !isWorking else { return }
        guard let url = item.previewURL else {
            status = .failed("No audio preview is available for \(item.name).")
            return
        }
        let targetDir = (projectFolder ?? root.appendingPathComponent("Freesound Stems", isDirectory: true))
            .appendingPathComponent("Stems", isDirectory: true)
        requestToken += 1
        let current = requestToken
        status = .working("Downloading \(item.name)…")
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        client.send(request) { [weak self] result in
            guard let self = self, current == self.requestToken else { return }
            do {
                let (data, response) = try result.get()
                guard (200..<300).contains(response.statusCode), !data.isEmpty else {
                    self.status = .failed("Freesound audio download failed (HTTP \(response.statusCode)).")
                    return
                }
                try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true, attributes: nil)
                let file = targetDir.appendingPathComponent(ProjectStore.safeName(item.name) + ".mp3")
                try data.write(to: file, options: .atomic)
                self.status = .done("Loaded \(item.name) into \(StemKind(rawValue: slot)?.title ?? "deck").")
                self.onSingleLoaded?(file, slot)
            } catch {
                self.status = .failed("Could not download \(item.name): \(error.localizedDescription)")
            }
        }
    }
}
