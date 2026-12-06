import Combine
import Foundation

/// Saved settings for the stem splitter. The shared secret is not here; it lives in the Keychain.
public struct SplitterSettings: Codable, Equatable {
    /// Where the splitter service runs, for example "http://my-mac.local:8765".
    public var address = ""
    /// Also keep every instrument as its own file, for editing in Ableton Live.
    public var everyInstrument = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        address = try values.decodeIfPresent(String.self, forKey: .address) ?? ""
        everyInstrument = try values.decodeIfPresent(Bool.self, forKey: .everyInstrument) ?? false
    }
}

/// The requests the splitter service understands. See splitter/server.py.
public enum StemSplitter {
    public static let secretAccount = "splitter-secret"
    static let tokenHeader = "X-StudioBridge-Token"

    public struct Job: Equatable {
        public let id: String
        public let stems: [String]
        public let parts: [String]
    }

    static func base(_ address: String) -> URL? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "http://" + text }
        guard let url = URL(string: text), url.host != nil else { return nil }
        return url
    }

    public static func splitRequest(address: String, secret: String, fileName: String, audio: Data, everyInstrument: Bool) -> URLRequest? {
        guard let base = base(address), var components = URLComponents(url: base.appendingPathComponent("split"), resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = [
            URLQueryItem(name: "name", value: fileName),
            URLQueryItem(name: "detail", value: everyInstrument ? "6" : "4"),
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(secret, forHTTPHeaderField: tokenHeader)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = audio
        return request
    }

    public static func alignRequest(address: String, secret: String, fileName: String, audio: Data) -> URLRequest? {
        guard let base = base(address), var components = URLComponents(url: base.appendingPathComponent("align"), resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = [URLQueryItem(name: "name", value: fileName)]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(secret, forHTTPHeaderField: tokenHeader)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = audio
        return request
    }

    public static func fileRequest(address: String, secret: String, job: String, path: String) -> URLRequest? {
        guard let base = base(address) else { return nil }
        var request = URLRequest(url: base.appendingPathComponent("jobs").appendingPathComponent(job).appendingPathComponent(path))
        request.setValue(secret, forHTTPHeaderField: tokenHeader)
        return request
    }

    /// Reads the service's answer to a split request.
    public static func job(from data: Data, status: Int) throws -> Job {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 200, let id = json?["id"] as? String, let stems = json?["stems"] as? [String], !stems.isEmpty {
            return Job(id: id, stems: stems, parts: json?["parts"] as? [String] ?? [])
        }
        if let message = json?["error"] as? String, !message.isEmpty { throw ServiceError(message) }
        throw ServiceError("The splitter answered in a way the app did not understand (code \(status)).")
    }

    static func checkFile(_ data: Data, status: Int, name: String) throws -> Data {
        guard status == 200, data.count > 44 else {
            throw ServiceError("The splitter did not send back the \(name) part (code \(status)).")
        }
        return data
    }
}

/// Splits a song into backing, rhythm and vocals on the home splitter service. Main thread only.
public final class SplitterSession: ObservableObject {
    public enum Status: Equatable {
        case idle
        case working(String)
        case failed(String)
        case done(String)
    }

    @Published public private(set) var address: String
    @Published public private(set) var everyInstrument: Bool
    @Published public private(set) var hasSecret = false
    @Published public private(set) var status = Status.idle
    /// The separate instrument files from the last split, for dragging into Ableton Live.
    @Published public private(set) var parts: [URL] = []

    /// Called with the three deck files once a split has finished: backing, rhythm, vocals.
    public var onStems: (([URL]) -> Void)?
    public var onSettingsChanged: ((SplitterSettings) -> Void)?
    /// Called with the start time of each lyric line once the vocal has been listened to.
    public var onTimings: (([Double]) -> Void)?
    /// Called after sliced stems are copied to the central Documents stems archive.
    public var onArchiveUpdated: (() -> Void)?

    private let client: HTTPClient
    private let secrets: SecretStore
    private let root: URL
    private let archiveRoot: URL?
    private var run = 0
    private var currentSource: URL?

    public init(settings: SplitterSettings = SplitterSettings(), client: HTTPClient = URLSessionHTTPClient(timeout: 1800),
                secrets: SecretStore = KeychainStore(), root: URL = ProjectStore.defaultRoot,
                archiveRoot: URL? = nil) {
        self.client = client
        self.secrets = secrets
        self.root = root
        self.archiveRoot = archiveRoot
        address = settings.address
        everyInstrument = settings.everyInstrument
        hasSecret = !(secrets.read(StemSplitter.secretAccount) ?? "").isEmpty
    }

    public var isConfigured: Bool {
        return hasSecret && StemSplitter.base(address) != nil
    }

    public var isWorking: Bool {
        if case .working = status { return true }
        return false
    }

    private var settings: SplitterSettings {
        var result = SplitterSettings()
        result.address = address
        result.everyInstrument = everyInstrument
        return result
    }

    public func setEveryInstrument(_ value: Bool) {
        everyInstrument = value
        onSettingsChanged?(settings)
    }

    /// Saves the service's address and, if given, its secret (to the Keychain).
    public func configure(address newAddress: String, secret: String) {
        address = newAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            hasSecret = secrets.save(trimmed, for: StemSplitter.secretAccount)
        }
        onSettingsChanged?(settings)
        status = isConfigured ? .done("Splitter saved.") : .failed("Enter the splitter's address and secret.")
    }

    /// One-time setup hand-over: if `file` exists it holds {"address": ..., "secret": ...}. The
    /// secret goes into the Keychain and the file is deleted, so it does not stay on disk.
    public func importSetup(from file: URL) {
        guard let data = try? Data(contentsOf: file) else { return }
        try? FileManager.default.removeItem(at: file)
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else { return }
        configure(address: json["address"] ?? address, secret: json["secret"] ?? "")
        if isConfigured { status = .idle }
    }

    /// Where a song's parts are saved: beside the song if it already lives in a project folder,
    /// otherwise under Projects/Splits.
    func folder(for source: URL) -> URL {
        let name = ProjectStore.safeName(source.deletingPathExtension().lastPathComponent)
        let parent = source.deletingLastPathComponent().standardizedFileURL
        let inProject = parent.path.hasPrefix(root.standardizedFileURL.path + "/")
        return (inProject ? parent : root.appendingPathComponent("Splits", isDirectory: true))
            .appendingPathComponent(name + " parts", isDirectory: true)
    }

    public func split(_ source: URL) {
        guard !isWorking else { return }
        guard let secret = secrets.read(StemSplitter.secretAccount), !secret.isEmpty, StemSplitter.base(address) != nil else {
            hasSecret = !(secrets.read(StemSplitter.secretAccount) ?? "").isEmpty
            status = .failed("The splitter is not set up yet.")
            return
        }
        guard let audio = try? Data(contentsOf: source), !audio.isEmpty else {
            status = .failed("\(source.lastPathComponent) could not be read.")
            return
        }
        guard let request = StemSplitter.splitRequest(address: address, secret: secret, fileName: source.lastPathComponent,
                                                      audio: audio, everyInstrument: everyInstrument) else {
            status = .failed("The splitter's address is not valid.")
            return
        }
        run += 1
        let current = run
        currentSource = source
        let wantParts = everyInstrument
        status = .working("Splitting \(source.lastPathComponent)… about a minute for a full song.")
        client.send(request) { [weak self] result in
            guard let self = self, current == self.run else { return }
            switch result {
            case .failure:
                self.status = .failed("The splitter could not be reached. Check that the Mac running it is on and logged in.")
            case let .success((data, response)):
                do {
                    let job = try StemSplitter.job(from: data, status: response.statusCode)
                    let folder = self.folder(for: source)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: nil)
                    var wanted: [(path: String, file: URL, isPart: Bool)] = job.stems.map {
                        ($0 + ".wav", folder.appendingPathComponent($0.capitalized + ".wav"), false)
                    }
                    if wantParts {
                        let partsFolder = folder.appendingPathComponent("Instruments", isDirectory: true)
                        try FileManager.default.createDirectory(at: partsFolder, withIntermediateDirectories: true, attributes: nil)
                        wanted += job.parts.map { ("parts/" + $0 + ".wav", partsFolder.appendingPathComponent($0.capitalized + ".wav"), true) }
                    }
                    self.status = .working("Fetching the parts…")
                    self.fetch(wanted, at: 0, job: job, secret: secret, run: current)
                } catch {
                    self.status = .failed(error.localizedDescription)
                }
            }
        }
    }

    private func fetch(_ wanted: [(path: String, file: URL, isPart: Bool)], at index: Int, job: StemSplitter.Job, secret: String, run current: Int) {
        guard current == run else { return }
        guard index < wanted.count else {
            let stems = wanted.filter { !$0.isPart }.map { $0.file }
            let fetchedParts = wanted.filter { $0.isPart }.map { $0.file }
            let sourceURL = currentSource
            if let sourceURL = sourceURL {
                // Restore full original master quality by folding Demucs's lost high-frequency
                // residual back into Backing (and into Other when separate instrument parts exist).
                if let backingIdx = stems.firstIndex(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == "backing" }) {
                    StemQuality.restoreMasterQuality(original: sourceURL, stems: stems, targetIndex: backingIdx)
                }
                if !fetchedParts.isEmpty,
                   let otherIdx = fetchedParts.firstIndex(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == "other" }) {
                    StemQuality.restoreMasterQuality(original: sourceURL, stems: fetchedParts, targetIndex: otherIdx)
                }
            }
            parts = fetchedParts
            archiveStems(stems: stems, parts: parts)
            status = .done(parts.isEmpty ? "Split into backing, rhythm and vocals." : "Split into three deck parts and \(parts.count) instruments.")
            onStems?(stems)
            return
        }
        let item = wanted[index]
        guard let request = StemSplitter.fileRequest(address: address, secret: secret, job: job.id, path: item.path) else {
            status = .failed("The splitter's address is not valid.")
            return
        }
        client.send(request) { [weak self] result in
            guard let self = self, current == self.run else { return }
            do {
                let (data, response) = try result.get()
                try StemSplitter.checkFile(data, status: response.statusCode, name: item.file.deletingPathExtension().lastPathComponent)
                    .write(to: item.file, options: .atomic)
                self.fetch(wanted, at: index + 1, job: job, secret: secret, run: current)
            } catch {
                self.status = .failed((error as? ServiceError)?.message ?? "A part could not be fetched or saved: \(error.localizedDescription)")
            }
        }
    }

    /// Listens to a vocal recording and works out when each lyric line starts.
    public func timeLyrics(vocals: URL, lines: [String]) {
        guard !isWorking, !lines.isEmpty else { return }
        guard let secret = secrets.read(StemSplitter.secretAccount), !secret.isEmpty,
              let audio = try? Data(contentsOf: vocals), !audio.isEmpty,
              let request = StemSplitter.alignRequest(address: address, secret: secret, fileName: vocals.lastPathComponent, audio: audio) else {
            status = .failed("The lyrics could not be timed: the splitter is not set up or the vocal file is missing.")
            return
        }
        run += 1
        let current = run
        status = .working("Listening to the vocal to time the lyrics… about half a minute.")
        client.send(request) { [weak self] result in
            guard let self = self, current == self.run else { return }
            do {
                let (data, response) = try result.get()
                let words = try LyricAligner.words(from: data, status: response.statusCode)
                guard let outcome = LyricAligner.align(lines: lines, words: words) else {
                    self.status = .failed("The words in this recording do not match the lyrics closely enough to time them. You can still tap them in.")
                    return
                }
                self.status = .done("Lyrics timed to the song (\(Int((outcome.matched * 100).rounded()))% of the words recognised).")
                self.onTimings?(outcome.times)
            } catch let error as ServiceError {
                self.status = .failed(error.message)
            } catch {
                self.status = .failed("The timing service could not be reached. Check that the Mac running it is on and logged in.")
            }
        }
    }

    public func cancel() {
        run += 1
        if isWorking { status = .idle }
    }

    /// Saves a recallable copy of sliced stems under
    /// `~/Documents/studiobridge-ai/stems/<songname>-<random-id>/` when `archiveRoot` is set.
    private func archiveStems(stems: [URL], parts: [URL]) {
        guard let archiveRoot = archiveRoot, let first = stems.first else { return }
        let partsDir = first.deletingLastPathComponent()
        let songDir = partsDir.deletingLastPathComponent()
        let songName = songDir.lastPathComponent == "Splits"
            ? partsDir.lastPathComponent.replacingOccurrences(of: " parts", with: "")
            : songDir.lastPathComponent
        let dest = archiveRoot.appendingPathComponent(StemLibrary.stemArchiveFolderName(for: songName), isDirectory: true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dest, withIntermediateDirectories: true, attributes: nil)
            for file in stems {
                try? fm.copyItem(at: file, to: dest.appendingPathComponent(file.lastPathComponent))
            }
            if !parts.isEmpty {
                let instrumentsDest = dest.appendingPathComponent("Instruments", isDirectory: true)
                try fm.createDirectory(at: instrumentsDest, withIntermediateDirectories: true, attributes: nil)
                for file in parts {
                    try? fm.copyItem(at: file, to: instrumentsDest.appendingPathComponent(file.lastPathComponent))
                }
            }
            onArchiveUpdated?()
        } catch {
            // Archiving is best-effort; the stems already saved beside the song remain usable.
        }
    }
}
