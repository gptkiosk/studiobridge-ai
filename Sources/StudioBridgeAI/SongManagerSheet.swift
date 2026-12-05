import AppKit
import StudioBridgeCore
import SwiftUI
import UniformTypeIdentifiers

/// Sheet for individually backing up (.zip) and safely cleaning up (moving to Trash) saved songs,
/// with an opt-in checkbox (OFF by default) for also removing related custom/archived stems.
struct SongManagerSheet: View {
    @ObservedObject var session: SongSession
    @ObservedObject var hub: AudioHub
    @ObservedObject var stemLibrary: StemLibrarySession
    @Binding var isPresented: Bool

    @State private var items: [SongInventoryItem] = []
    @State private var confirmCleanupItem: SongInventoryItem?
    @State private var removeRelatedStems: Bool = false
    @State private var includeStemsInBackup: Bool = true
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isWorking: Bool = false

    private var totalProjectBytes: Int64 {
        return items.reduce(Int64(0)) { $0 + $1.projectBytes }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            if let target = confirmCleanupItem {
                cleanupConfirmationCard(for: target)
            }

            if let msg = statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.good)
                    Text(msg).font(.system(size: 12, weight: .medium)).foregroundColor(Theme.ink)
                    Spacer()
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.good.opacity(0.14)))
            }

            if let err = errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Theme.warn)
                    Text(err).font(.system(size: 12)).foregroundColor(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.warn.opacity(0.14)))
            }

            songList

            footer
        }
        .padding(18)
        .frame(width: 700, height: 580)
        .background(Theme.background.edgesIgnoringSafeArea(.all))
        .onAppear { self.refresh() }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "archivebox.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.accentGold)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Backup & Clean Up Songs")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Text("Back up individual songs to .zip or move unwanted songs to Trash · Custom stems are kept by default")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.dim)
                }
            }
            Spacer()
            Button("Done") { self.isPresented = false }
        }
    }

    // MARK: - Cleanup Confirmation Card

    private func cleanupConfirmationCard(for item: SongInventoryItem) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "trash.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(Theme.recordRed)
                    Text("Clean up \"\(item.name)\"?")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Theme.ink)
                    Spacer()
                }

                Text("Moves the song folder (full song audio, recordings/takes, and lyrics — \(SongMaintenance.formatBytes(item.projectBytes))) to macOS Trash so you can recover it if needed.")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)

                if !item.relatedStemFolders.isEmpty {
                    let count = item.relatedStemFolders.count
                    let folderWord = count == 1 ? "folder" : "folders"
                    let stemBytes = SongMaintenance.formatBytes(item.relatedStemsBytes)
                    VStack(alignment: .leading, spacing: 4) {
                        StudioCheckbox(
                            title: "Also remove related custom & archived stems in Documents/studiobridge-ai/stems (\(count) \(folderWord) · \(stemBytes))",
                            isOn: $removeRelatedStems
                        )
                        Text("Off by default so your reusable sliced stems and Voice-to-Stem grooves stay in your stem library.")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.faint)
                            .padding(.leading, 24)
                    }
                    .padding(9)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surfaceWell))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
                } else {
                    Text("No related custom stem folders found in Documents/studiobridge-ai/stems.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.faint)
                }

                HStack(spacing: 10) {
                    Button(action: { self.backup(item) }) {
                        HStack(spacing: 5) {
                            Image(systemName: "square.and.arrow.up")
                            Text("Back Up First (.zip)…")
                        }
                    }
                    .disabled(isWorking)

                    Spacer()

                    Button("Cancel") {
                        self.confirmCleanupItem = nil
                        self.removeRelatedStems = false
                    }
                    .disabled(isWorking)

                    Button(action: { self.performCleanup(item) }) {
                        HStack(spacing: 5) {
                            Image(systemName: "trash")
                            Text("Move to Trash")
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.recordRed))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .disabled(isWorking)
                }
            }
        }
    }

    // MARK: - Song List

    private var songList: some View {
        Card {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 28))
                        .foregroundColor(Theme.faint)
                    Text("No saved songs found")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.ink)
                    Text("Songs you create live in \(session.projectsRoot.path).")
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: true) {
                    VStack(spacing: 8) {
                        ForEach(items) { item in
                            self.songRow(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func songRow(_ item: SongInventoryItem) -> some View {
        let isOpen = session.projectFolder?.standardizedFileURL == item.folder.standardizedFileURL
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(Theme.ink)
                    if isOpen {
                        Text("OPEN")
                            .font(.system(size: 9, weight: .heavy))
                            .tracking(0.8)
                            .foregroundColor(Theme.inkOnAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accentGold))
                    }
                }
                HStack(spacing: 8) {
                    Text(SongMaintenance.formatBytes(item.projectBytes))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.accentGold)
                    if item.hasAudio { tag("Full song") }
                    if item.hasLyrics { tag("Lyrics") }
                    if item.hasRecordings { tag("Takes") }
                    if !item.relatedStemFolders.isEmpty {
                        let n = item.relatedStemFolders.count
                        tag("\(n) custom stem \(n == 1 ? "folder" : "folders") · \(SongMaintenance.formatBytes(item.relatedStemsBytes))")
                    }
                }
            }
            Spacer(minLength: 8)
            Button("Back Up…") {
                self.backup(item)
            }
            .disabled(isWorking)
            .help("Save a .zip backup of this song (and its related stems if checked below)")

            Button("Clean Up…") {
                self.statusMessage = nil
                self.errorMessage = nil
                self.removeRelatedStems = false // Always OFF by default
                self.confirmCleanupItem = item
            }
            .disabled(isWorking)
            .help("Move this song's full audio, recordings, and lyrics to Trash")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surfaceWell))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(confirmCleanupItem?.id == item.id ? Theme.recordRed.opacity(0.6) : Theme.stroke, lineWidth: 1)
        )
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundColor(Theme.dim)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Theme.surface))
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            StudioCheckbox(
                title: "Include related custom stems in .zip backups",
                isOn: $includeStemsInBackup
            )
            Spacer()
            Text("\(items.count) \(items.count == 1 ? "song" : "songs") · \(SongMaintenance.formatBytes(totalProjectBytes))")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(Theme.dim)
            Button("Refresh") { self.refresh() }
                .disabled(isWorking)
        }
    }

    // MARK: - Actions

    private func refresh() {
        items = SongMaintenance.scan(projectsRoot: session.projectsRoot, stemsRoot: StemLibrary.defaultStemsRoot)
    }

    private func backup(_ item: SongInventoryItem) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(item.name) Backup.zip"
        panel.prompt = "Save Backup"
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        isWorking = true
        statusMessage = nil
        errorMessage = nil
        let includeStems = includeStemsInBackup
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try SongMaintenance.backup(item: item, includeRelatedStems: includeStems, to: dest)
                DispatchQueue.main.async {
                    self.isWorking = false
                    self.statusMessage = "Backed up \"\(item.name)\" to \(dest.lastPathComponent)."
                }
            } catch {
                DispatchQueue.main.async {
                    self.isWorking = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func performCleanup(_ item: SongInventoryItem) {
        isWorking = true
        statusMessage = nil
        errorMessage = nil

        let wasOpen = session.projectFolder?.standardizedFileURL == item.folder.standardizedFileURL
        if wasOpen {
            hub.stop()
            for slot in 0..<AudioHub.audioSlots {
                if let file = hub.files[slot], file.standardizedFileURL.path.hasPrefix(item.folder.standardizedFileURL.path) {
                    hub.clear(slot: slot)
                }
            }
            session.closeProject()
        }

        let deleteStems = removeRelatedStems
        do {
            let report = try SongMaintenance.cleanup(item: item, removeRelatedStems: deleteStems)
            confirmCleanupItem = nil
            removeRelatedStems = false
            isWorking = false
            refresh()
            if report.trashedStemFolders > 0 {
                stemLibrary.refreshLocalLibrary()
                statusMessage = "Moved \"\(report.songName)\" and \(report.trashedStemFolders) custom stem \(report.trashedStemFolders == 1 ? "folder" : "folders") to Trash (\(SongMaintenance.formatBytes(report.reclaimedBytes)))."
            } else {
                statusMessage = "Moved \"\(report.songName)\" to Trash (\(SongMaintenance.formatBytes(report.reclaimedBytes))) — custom stems kept."
            }
        } catch {
            isWorking = false
            errorMessage = "Could not clean up \"\(item.name)\": \(error.localizedDescription)"
        }
    }
}
