import Foundation

/// One saved song project along with its disk size and any matching custom/archived stem folders
/// under `~/Documents/studiobridge-ai/stems/`.
public struct SongInventoryItem: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let folder: URL
    public let projectBytes: Int64
    public let relatedStemFolders: [URL]
    public let relatedStemsBytes: Int64
    public let hasLyrics: Bool
    public let hasRecordings: Bool
    public let hasAudio: Bool
    public let modifiedDate: Date

    public init(
        name: String,
        folder: URL,
        projectBytes: Int64,
        relatedStemFolders: [URL],
        relatedStemsBytes: Int64,
        hasLyrics: Bool,
        hasRecordings: Bool,
        hasAudio: Bool,
        modifiedDate: Date
    ) {
        self.id = folder.standardizedFileURL.path
        self.name = name
        self.folder = folder
        self.projectBytes = projectBytes
        self.relatedStemFolders = relatedStemFolders
        self.relatedStemsBytes = relatedStemsBytes
        self.hasLyrics = hasLyrics
        self.hasRecordings = hasRecordings
        self.hasAudio = hasAudio
        self.modifiedDate = modifiedDate
    }
}

/// Summary of what a song cleanup operation moved to Trash.
public struct SongCleanupReport: Equatable {
    public let songName: String
    public let trashedProject: Bool
    public let trashedStemFolders: Int
    public let reclaimedBytes: Int64
}

/// Scans saved songs, exports `.zip` backups, and safely moves unwanted songs (full song, lyrics,
/// recordings) to macOS Trash — leaving related custom/archived stems untouched unless opted in.
public enum SongMaintenance {
    private static let audioExtensions: Set<String> = ["wav", "mp3", "m4a", "aiff", "aif", "flac"]

    /// Builds the normalized slug prefix used to match archived stem folders for a song name.
    public static func slug(for songName: String) -> String {
        let lower = songName.lowercased()
        let parts = lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return parts.isEmpty ? "song" : parts.joined(separator: "-")
    }

    /// Lists all saved songs under `projectsRoot` with their sizes and matching stem folders under `stemsRoot`.
    public static func scan(
        projectsRoot: URL = ProjectStore.defaultRoot,
        stemsRoot: URL = StemLibrary.defaultStemsRoot
    ) -> [SongInventoryItem] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: projectsRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let allStemFolders: [URL] = (try? fm.contentsOfDirectory(
            at: stemsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ))?.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        } ?? []

        var items: [SongInventoryItem] = []
        for folder in entries {
            let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            guard values?.isDirectory == true else { continue }
            let name = folder.lastPathComponent
            let songSlug = slug(for: name)
            let related = allStemFolders.filter { stemFolder in
                let folderName = stemFolder.lastPathComponent.lowercased()
                return folderName == songSlug || folderName.hasPrefix(songSlug + "-")
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }

            let projBytes = directorySize(folder)
            let stemsBytes = related.reduce(Int64(0)) { $0 + directorySize($1) }
            let hasLyrics = fm.fileExists(atPath: folder.appendingPathComponent("Lyrics.txt").path)
            let takesDir = folder.appendingPathComponent("Takes", isDirectory: true)
            let hasRecordings = ((try? fm.contentsOfDirectory(atPath: takesDir.path)) ?? []).contains {
                let ext = ($0 as NSString).pathExtension.lowercased()
                return audioExtensions.contains(ext) || ext == "json"
            }
            let hasAudio = containsAudio(in: folder)
            let modified = values?.contentModificationDate ?? Date.distantPast

            items.append(SongInventoryItem(
                name: name,
                folder: folder,
                projectBytes: projBytes,
                relatedStemFolders: related,
                relatedStemsBytes: stemsBytes,
                hasLyrics: hasLyrics,
                hasRecordings: hasRecordings,
                hasAudio: hasAudio,
                modifiedDate: modified
            ))
        }

        return items.sorted { $0.modifiedDate > $1.modifiedDate }
    }

    /// Creates a Finder-compatible `.zip` backup of a song (and optionally its related custom stems).
    public static func backup(
        item: SongInventoryItem,
        includeRelatedStems: Bool = true,
        to destinationZip: URL
    ) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: item.folder.path) else {
            throw ServiceError("The song folder could not be found.")
        }

        let stagingRoot = fm.temporaryDirectory.appendingPathComponent("StudioBridge-Backup-\(UUID().uuidString)", isDirectory: true)
        let bundleFolder = stagingRoot.appendingPathComponent(item.name + " Backup", isDirectory: true)
        defer { try? fm.removeItem(at: stagingRoot) }

        try fm.createDirectory(at: bundleFolder, withIntermediateDirectories: true)
        let songDest = bundleFolder.appendingPathComponent(item.folder.lastPathComponent, isDirectory: true)
        try fm.copyItem(at: item.folder, to: songDest)

        if includeRelatedStems && !item.relatedStemFolders.isEmpty {
            let stemsDest = bundleFolder.appendingPathComponent("Custom Stems", isDirectory: true)
            try fm.createDirectory(at: stemsDest, withIntermediateDirectories: true)
            for stemFolder in item.relatedStemFolders where fm.fileExists(atPath: stemFolder.path) {
                let dest = stemsDest.appendingPathComponent(stemFolder.lastPathComponent, isDirectory: true)
                try fm.copyItem(at: stemFolder, to: dest)
            }
        }

        if fm.fileExists(atPath: destinationZip.path) {
            try fm.removeItem(at: destinationZip)
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", bundleFolder.path, destinationZip.path]
        let stderr = Pipe()
        proc.standardError = stderr
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            let msg = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "Unknown zip error"
            throw ServiceError("Could not create backup archive: \(msg.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    /// Moves a song's project folder (full song, lyrics, recordings) to macOS Trash.
    /// `removeRelatedStems` defaults to `false` so custom/archived stems in Documents are preserved
    /// unless the user explicitly opts in.
    @discardableResult
    public static func cleanup(
        item: SongInventoryItem,
        removeRelatedStems: Bool = false
    ) throws -> SongCleanupReport {
        let fm = FileManager.default
        var trashedProject = false
        var trashedStems = 0
        var reclaimed: Int64 = 0

        if fm.fileExists(atPath: item.folder.path) {
            try moveToTrashOrRemove(item.folder)
            trashedProject = true
            reclaimed += item.projectBytes
        }

        if removeRelatedStems {
            for stemFolder in item.relatedStemFolders where fm.fileExists(atPath: stemFolder.path) {
                let size = directorySize(stemFolder)
                try moveToTrashOrRemove(stemFolder)
                trashedStems += 1
                reclaimed += size
            }
        }

        return SongCleanupReport(
            songName: item.name,
            trashedProject: trashedProject,
            trashedStemFolders: trashedStems,
            reclaimedBytes: reclaimed
        )
    }

    /// Formats a byte count cleanly for display (e.g. "42.3 MB").
    public static func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    private static func moveToTrashOrRemove(_ url: URL) throws {
        let fm = FileManager.default
        do {
            var resulting: NSURL?
            try fm.trashItem(at: url, resultingItemURL: &resulting)
        } catch {
            // In headless temp/CI directories without a Trash volume, fall back to removeItem.
            try fm.removeItem(at: url)
        }
    }

    private static func directorySize(_ folder: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true,
                  let size = vals.fileSize else { continue }
            total += Int64(size)
        }
        return total
    }

    private static func containsAudio(in folder: URL) -> Bool {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return false
        }
        for case let fileURL as URL in enumerator {
            if audioExtensions.contains(fileURL.pathExtension.lowercased()) {
                return true
            }
        }
        return false
    }
}
