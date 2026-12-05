import Combine
import Foundation

/// The Record screen's state: the parts the user adds to a song, their takes, and the export.
///
/// It drives the deck directly and hears back from it through one callback. Everything published
/// here changes on the main thread.
public final class RecordingSession: ObservableObject {
    public enum Status: Equatable {
        case idle
        case working(String)
        case failed(String)
        case done(String)
    }

    @Published public private(set) var recording = SongRecording()
    /// The song folder being worked in; nil until a song exists.
    @Published public private(set) var folder: URL?
    /// The part that Record will add a take to.
    @Published public private(set) var armed = 0
    @Published public private(set) var status = Status.idle
    @Published public private(set) var isExporting = false
    @Published public private(set) var progress = 0.0
    @Published public private(set) var lastExport: URL?

    /// Supplies the song's musical key for key-matched Auto-Tune vocal correction.
    public var songKey: () -> MusicalKey = { MusicalKey() }

    private let hub: AudioHub
    private let work = DispatchQueue(label: "com.bamcio.studiobridge.recording", qos: .userInitiated)
    private var rendered: [Int: URL] = [:]
    private var generation = 0

    public init(hub: AudioHub) {
        self.hub = hub
        hub.onRecordingFinished = { [weak self] take in
            self?.keep(take)
        }
    }

    public var armedPart: Part? {
        return recording.parts.first { $0.id == armed }
    }

    // MARK: Song

    /// Switches to another song's recordings (or to none).
    public func setFolder(_ url: URL?) {
        guard url != folder else { return }
        if hub.isRecording { hub.stopRecording() }
        folder = url
        rendered = [:]
        lastExport = nil
        status = .idle
        recording = url.map { TakeStore.load(song: $0) } ?? SongRecording()
        armed = recording.parts.first?.id ?? 0
        hub.setPolish(recording.polish)
        hub.setDrumKit(recording.drumKit)
        hub.setGuitarTone(recording.guitarTone)
        rebuild(Set(recording.parts.map { $0.id }))
    }

    private func save() {
        guard let folder = folder else { return }
        do {
            try TakeStore.save(recording, song: folder)
        } catch {
            status = .failed("The recordings could not be saved: \(error.localizedDescription)")
        }
    }

    // MARK: Parts

    public func arm(_ id: Int) {
        guard recording.parts.contains(where: { $0.id == id }), !hub.isRecording else { return }
        armed = id
    }

    /// Adds a part and makes it the one Record will use.
    @discardableResult
    public func addPart(named name: String, drums: Bool = false) -> Int {
        let id = recording.takeID()
        recording.parts.append(Part(id: id, name: recording.freeName(name), isVocal: false, isDrums: drums))
        armed = id
        save()
        return id
    }

    /// Removes a part. Its files go to the Trash, not away for good.
    public func removePart(_ id: Int) {
        guard let index = recording.parts.firstIndex(where: { $0.id == id }), !recording.parts[index].isVocal, !hub.isRecording else { return }
        let part = recording.parts.remove(at: index)
        if let folder = folder {
            let directory = TakeStore.folder(in: folder)
            for name in part.takes.map({ $0.file }) + [part.imported].compactMap({ $0 }) {
                trash(directory.appendingPathComponent(name))
            }
            trash(TakeStore.mixFile(for: part, song: folder))
        }
        if armed == id { armed = recording.parts.first?.id ?? 0 }
        rendered[id] = nil
        save()
        pushToDeck()
    }

    public func setLevel(_ level: Float, part id: Int) {
        guard let index = recording.parts.firstIndex(where: { $0.id == id }) else { return }
        recording.parts[index].level = min(max(level, 0), 1)
        hub.setExtraMix(id: id, volume: recording.parts[index].level, muted: recording.parts[index].muted)
        save()
    }

    public func setMuted(_ muted: Bool, part id: Int) {
        guard let index = recording.parts.firstIndex(where: { $0.id == id }) else { return }
        recording.parts[index].muted = muted
        hub.setExtraMix(id: id, volume: recording.parts[index].level, muted: muted)
        save()
    }

    /// Brings in a finished audio file as a part's sound, copying it into the song's folder. It
    /// is assumed to start where the song starts.
    public func importAudio(_ source: URL, into id: Int) {
        guard let folder = folder, let index = recording.parts.firstIndex(where: { $0.id == id }), !recording.parts[index].isDrums else { return }
        let directory = TakeStore.folder(in: folder)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
            let ext = source.pathExtension.isEmpty ? "wav" : source.pathExtension
            let target = TakeStore.freeFile(named: recording.parts[index].name + " (imported)", ext: ext, in: directory)
            try FileManager.default.copyItem(at: source, to: target)
            if let old = recording.parts[index].imported { trash(directory.appendingPathComponent(old)) }
            recording.parts[index].imported = target.lastPathComponent
            save()
            rebuild([id])
            status = .done("\(source.lastPathComponent) is now the \(recording.parts[index].name) part.")
        } catch {
            status = .failed("That file could not be brought in: \(error.localizedDescription)")
        }
    }

    /// Goes back to the part's own takes.
    public func removeImport(part id: Int) {
        guard let folder = folder, let index = recording.parts.firstIndex(where: { $0.id == id }), let name = recording.parts[index].imported else { return }
        trash(TakeStore.folder(in: folder).appendingPathComponent(name))
        recording.parts[index].imported = nil
        save()
        rebuild([id])
    }

    // MARK: Takes

    public var canRecord: Bool {
        return folder != nil && armedPart != nil && !isExporting
    }

    public func toggleRecording() {
        if hub.isRecording {
            hub.stopRecording()
            return
        }
        guard let folder = folder, let part = armedPart, !isExporting else { return }
        status = .idle
        if part.isDrums {
            hub.startDrumRecording()
            return
        }
        let directory = TakeStore.folder(in: folder)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        } catch {
            status = .failed("The Takes folder could not be made: \(error.localizedDescription)")
            return
        }
        hub.startRecording(to: TakeStore.freeFile(named: part.name + " take", ext: "wav", in: directory))
    }

    private func keep(_ take: RecordedTake) {
        guard let folder = folder, let index = recording.parts.firstIndex(where: { $0.id == armed }) else { return }
        let name: String
        if let url = take.url {
            name = url.lastPathComponent
        } else {
            let directory = TakeStore.folder(in: folder)
            let url = TakeStore.freeFile(named: recording.parts[index].name + " take", ext: "json", in: directory)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
                try JSONEncoder().encode(take.hits).write(to: url, options: .atomic)
            } catch {
                status = .failed("The drum take could not be saved: \(error.localizedDescription)")
                return
            }
            name = url.lastPathComponent
        }
        let firstVocal = recording.parts[index].isVocal && !recording.parts[index].hasAudio
        recording.parts[index].takes.append(Take(id: recording.takeID(), file: name, fileStart: take.fileStart, start: take.start, end: take.end))
        save()
        // With the user's own voice in the song, the guide singer steps aside.
        if firstVocal && hub.mode != .karaoke { hub.setMode(.karaoke) }
        status = .done("Take kept: \(DeckMath.timeText(take.start)) to \(DeckMath.timeText(take.end)).")
        rebuild([recording.parts[index].id])
    }

    public func setIncluded(_ included: Bool, take id: Int) {
        guard let (part, take) = find(take: id) else { return }
        recording.parts[part].takes[take].included = included
        save()
        rebuild([recording.parts[part].id])
    }

    /// Removes a take. Its file goes to the Trash.
    public func removeTake(_ id: Int) {
        guard let (part, take) = find(take: id), let folder = folder else { return }
        let removed = recording.parts[part].takes.remove(at: take)
        trash(TakeStore.folder(in: folder).appendingPathComponent(removed.file))
        save()
        rebuild([recording.parts[part].id])
    }

    /// Plays from just before a take so it can be judged in context.
    public func audition(take id: Int) {
        guard let (part, take) = find(take: id) else { return }
        hub.seek(to: max(0, recording.parts[part].takes[take].start - 2))
        if !hub.isPlaying { hub.play() }
    }

    private func find(take id: Int) -> (Int, Int)? {
        for (partIndex, part) in recording.parts.enumerated() {
            if let takeIndex = part.takes.firstIndex(where: { $0.id == id }) { return (partIndex, takeIndex) }
        }
        return nil
    }

    private func trash(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    // MARK: Sound

    public func setNudge(_ milliseconds: Int) {
        let clamped = min(max(milliseconds, -500), 500)
        guard clamped != recording.nudgeMs else { return }
        recording.nudgeMs = clamped
        save()
        rebuild(Set(recording.parts.filter { $0.imported == nil }.map { $0.id }))
    }

    public func setDrumSnap(_ division: Int) {
        guard division != recording.drumSnap else { return }
        recording.drumSnap = division
        save()
        rebuild(Set(recording.parts.filter { $0.isDrums }.map { $0.id }))
    }

    public func setDrumKit(_ program: Int) {
        guard program != recording.drumKit else { return }
        recording.drumKit = program
        hub.setDrumKit(program)
        save()
        rebuild(Set(recording.parts.filter { $0.isDrums }.map { $0.id }))
    }

    /// Lays a one-bar pattern under the whole song as a take in the drum part, making that part
    /// if the song has none. The hits sit on the song's tempo grid, starting at the first beat.
    @discardableResult
    public func addPattern(_ lanes: [(pad: Int, steps: [Int])], named name: String) -> Bool {
        guard let folder = folder, !hub.isRecording else { return false }
        let seconds = hub.duration > 0 ? hub.duration : DeckMath.barDuration(bpm: hub.bpm) * 8
        let hits = DrumKit.repeated(lanes, bpm: hub.bpm, seconds: seconds)
        guard !hits.isEmpty else { return false }
        let partID = recording.parts.first { $0.isDrums }?.id ?? addPart(named: "Drums", drums: true)
        guard let index = recording.parts.firstIndex(where: { $0.id == partID }) else { return false }
        let directory = TakeStore.folder(in: folder)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
            let url = TakeStore.freeFile(named: recording.parts[index].name + " " + ProjectStore.safeName(name), ext: "json", in: directory)
            try JSONEncoder().encode(hits).write(to: url, options: .atomic)
            recording.parts[index].takes.append(Take(id: recording.takeID(), file: url.lastPathComponent, fileStart: 0, start: 0, end: seconds))
        } catch {
            status = .failed("The pattern could not be saved: \(error.localizedDescription)")
            return false
        }
        save()
        status = .done("\(name) is now in the song's drum part.")
        rebuild([partID])
        return true
    }

    public func setPolish(_ polish: VocalPolish) {
        let tuneChanged = polish.tune != recording.polish.tune
        recording.polish = VocalPolish(preset: polish.preset, reverb: polish.reverb, tune: polish.tune)
        hub.setPolish(recording.polish)
        save()
        if tuneChanged {
            rebuild(Set(recording.parts.filter { $0.isVocal && $0.imported == nil }.map { $0.id }))
        }
    }

    public func setGuitarTone(_ tone: GuitarTonePreset) {
        guard tone != recording.guitarTone else { return }
        recording.guitarTone = tone
        hub.setGuitarTone(tone)
        save()
    }

    public func setFormat(_ format: ExportFormat) {
        recording.format = format
        save()
    }

    /// Joins the takes of the given parts again, off the main thread, then hands every part to the deck.
    private func rebuild(_ ids: Set<Int>) {
        guard let folder = folder else {
            hub.setExtras([])
            return
        }
        generation += 1
        let token = generation
        let parts = recording.parts.filter { ids.contains($0.id) }
        let nudge = recording.nudgeMs
        let snap = recording.drumSnap
        let kit = recording.drumKit
        let bpm = hub.bpm
        let tune = recording.polish.tune
        let key = songKey()
        work.async { [weak self] in
            var results: [Int: URL?] = [:]
            var problem: String?
            for part in parts {
                do {
                    results[part.id] = try PartRenderer.render(
                        part, song: folder, nudgeMs: nudge, bpm: bpm, drumSnap: snap, drumKit: kit,
                        vocalTune: tune, songKey: key
                    )
                } catch {
                    results[part.id] = .some(nil)
                    problem = "\(part.name) could not be put together: \(error.localizedDescription)"
                }
            }
            DispatchQueue.main.async {
                guard let self = self, self.folder == folder else { return }
                for (id, url) in results { self.rendered[id] = url }
                if let problem = problem { self.status = .failed(problem) }
                // A newer rebuild is on its way and will hand over the complete set.
                if token == self.generation { self.pushToDeck() }
            }
        }
    }

    private func pushToDeck() {
        hub.setExtras(recording.parts.compactMap { part in
            guard let url = rendered[part.id] else { return nil }
            return ExtraTrack(id: part.id, name: part.name, url: url, volume: part.level, muted: part.muted, polished: part.isVocal, isGuitar: part.isGuitar)
        })
    }

    // MARK: Export

    /// Writes everything that is audible now into one file in the song's Finished folder.
    public func export(title: String) {
        guard let folder = folder, !isExporting, !hub.isRecording else { return }
        let plan = hub.mixPlan()
        guard !plan.isEmpty else {
            status = .failed("There is nothing to export yet: every track is empty or switched off.")
            return
        }
        let directory = folder.appendingPathComponent("Finished", isDirectory: true)
        let format = recording.format
        isExporting = true
        progress = 0
        status = .working("Mixing the finished song…")
        work.async { [weak self] in
            var result: Result<URL, Error>
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
                let url = TakeStore.freeFile(named: ProjectStore.safeName(title), ext: format.rawValue, in: directory)
                do {
                    try Mixdown.render(plan, to: url, format: format) { fraction in
                        DispatchQueue.main.async { self?.progress = fraction }
                    }
                    result = .success(url)
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isExporting = false
                switch result {
                case let .success(url):
                    self.lastExport = url
                    self.status = .done("Saved \(url.lastPathComponent) in the song's Finished folder.")
                case let .failure(error):
                    self.status = .failed("The export did not finish: \(error.localizedDescription)")
                }
            }
        }
    }
}
